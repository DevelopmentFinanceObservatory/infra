# A zone has at most one entrypoint ruleset per phase, so a phase that already
# has one is imported.

locals {
  # The redirect below answers www at the edge. Until serve_from_lb flips, the
  # apex also sends the origin header to the holding-page load balancer in
  # one-data-commons. That is ONE's own origin, and the exposure is accepted.
  origin_hosts = [var.domain, local.preview_host, local.mcp_host]

  # /mcp and /v2/mcp have no edge limit: MCP connectors such as Claude.ai and
  # ChatGPT call them from a few shared egress addresses, so a per-IP limit
  # would block every user of a connector at once.
  api_path_prefixes = [
    "/api/v1/",
    "/api/search",
    "/api/datasets",
    "/api/graph",
  ]

  # The Pro plan allows two rate-limit rules, so /v2 shares the /api/v1 counter.
  api_v2_path_match   = "lower(http.request.uri.path) eq \"/v2\" or starts_with(lower(http.request.uri.path), \"/v2/\")"
  mcp_path_match      = "lower(http.request.uri.path) eq \"/v2/mcp\" or starts_with(lower(http.request.uri.path), \"/v2/mcp/\")"
  legacy_search_match = "lower(http.request.uri.path) eq \"/api/legacy-search\" or starts_with(lower(http.request.uri.path), \"/api/legacy-search/\")"

  # Each Studio turn runs the model harness, so these have a lower limit.
  studio_path_prefixes = [
    "/api/v1/studio",
    "/api/studio",
  ]

  # Lowercased because Next.js routes case-insensitively, so /API/SEARCH/resolve
  # reaches the API handler too.
  api_path_match = join(" or ", concat(
    [for prefix in local.api_path_prefixes : "starts_with(lower(http.request.uri.path), \"${prefix}\")"],
    [local.legacy_search_match],
    var.edge_v2_rate_limit_enabled ? ["((${local.api_v2_path_match}) and not (${local.mcp_path_match}))"] : [],
  ))
  studio_path_match = join(" or ", [for prefix in local.studio_path_prefixes : "starts_with(lower(http.request.uri.path), \"${prefix}\")"])

  # 60 s is the longest counting period the Pro plan allows, and one hour the
  # longest block.
  rate_limit_period_seconds = 60
  rate_limit_block_seconds  = 600

  cloudflare_managed_ruleset_id = "efb7b8c949ac4650a09736fc376e9aee"
  owasp_core_ruleset_id         = "4814384a9e5d4991b9815dcfc25d2f1f"
  # 949110, the one OWASP rule that acts. The others only add to the score.
  owasp_anomaly_rule_id = "6179ae15870a4bb7b2d480d4843b323c"
}

# The Cloud Armor policy in armor.tf requires this header. The expression names
# the hosts so that a later proxied record pointing at another origin never
# receives the secret. Anyone who can read Transform Rules on the zone can also
# read the value here.
resource "cloudflare_ruleset" "origin_auth" {
  zone_id     = var.cloudflare_zone_id
  name        = "Origin auth"
  description = "Add the origin secret the load balancer's Cloud Armor policy requires."
  kind        = "zone"
  phase       = "http_request_late_transform"

  rules = [
    {
      ref         = "origin_auth_header"
      description = "Add the origin secret header."
      expression  = "http.host in {${join(" ", formatlist("%q", local.origin_hosts))}}"
      action      = "rewrite"
      action_parameters = {
        headers = {
          (var.origin_auth_header_name) = {
            operation = "set"
            value     = local.origin_auth_header_value
          }
        }
      }
    },
  ]
}

# The zone's entrypoint for this phase is named "default". Changing the name or
# kind would replace the ruleset, so both match it.
import {
  to = cloudflare_ruleset.redirects
  id = "zones/${var.cloudflare_zone_id}/18fcf28e8e184da7913657eca0e726b9"
}

resource "cloudflare_ruleset" "redirects" {
  zone_id = var.cloudflare_zone_id
  name    = "default"
  kind    = "zone"
  phase   = "http_request_dynamic_redirect"

  rules = [
    {
      ref         = "www_to_apex"
      description = "Redirect www to the apex, keeping the path and query."
      expression  = "http.host eq \"www.${var.domain}\""
      action      = "redirect"
      action_parameters = {
        from_value = {
          status_code           = 301
          preserve_query_string = true
          target_url = {
            expression = "concat(\"https://${var.domain}\", http.request.uri.path)"
          }
        }
      }
    },
    {
      ref         = "mcp_host_to_apex"
      description = "Redirect every path on the MCP host except /mcp to the apex, keeping the path and query."
      expression  = "http.host eq \"${local.mcp_host}\" and not starts_with(lower(http.request.uri.path), \"/mcp\")"
      action      = "redirect"
      action_parameters = {
        from_value = {
          status_code           = 301
          preserve_query_string = true
          target_url = {
            expression = "concat(\"https://${var.domain}\", http.request.uri.path)"
          }
        }
      }
    },
  ]
}

# Each rule counts per IP and colo. The two expressions are disjoint, so a
# request counts against one rule.
resource "cloudflare_ruleset" "rate_limit" {
  zone_id     = var.cloudflare_zone_id
  name        = "Rate limit"
  description = "Per-IP rate limits on the website's data API and Studio routes."
  kind        = "zone"
  phase       = "http_ratelimit"

  rules = [
    {
      ref         = "studio_per_ip"
      description = "Block an IP for ${local.rate_limit_block_seconds} s after ${var.edge_studio_requests_per_minute} Studio requests in ${local.rate_limit_period_seconds} s."
      expression  = local.studio_path_match
      action      = "block"
      ratelimit = {
        characteristics     = ["ip.src", "cf.colo.id"]
        period              = local.rate_limit_period_seconds
        requests_per_period = var.edge_studio_requests_per_minute
        mitigation_timeout  = local.rate_limit_block_seconds
      }
    },
    {
      ref         = "api_per_ip"
      description = "Block an IP for ${local.rate_limit_block_seconds} s after ${var.edge_api_requests_per_minute} data API requests in ${local.rate_limit_period_seconds} s."
      expression  = "(${local.api_path_match}) and not (${local.studio_path_match})"
      action      = "block"
      ratelimit = {
        characteristics     = ["ip.src", "cf.colo.id"]
        period              = local.rate_limit_period_seconds
        requests_per_period = var.edge_api_requests_per_minute
        mitigation_timeout  = local.rate_limit_block_seconds
      }
    },
  ]
}

locals {
  # Both prefixes, as the browser sends them: the SDK reads a manifest under
  # /api/v1/datasets and a file under /api/datasets. The edge-logs stack's
  # Logpush filter must include both.
  dataset_path_prefixes = ["/api/datasets/", "/api/v1/datasets/"]

  # The Pro plan has no regex, so the paths are matched with wildcard, which
  # ignores case and lets * span slashes. Each pattern is therefore paired with
  # a test that rules out a deeper path, the manifest's /file selector included.
  # A derived frame's manifest and selector stay uncached. Share slot data is
  # left out, since a share that is withdrawn has no purge path. The heads route
  # is cached per ?spec_id=, under its full-URI cache key.
  edge_cache_path_match = join(" or ", concat(
    [for prefix in local.dataset_path_prefixes : "(http.request.uri.path wildcard \"${prefix}spec_*/cv_*/files/*\" and not http.request.uri.path wildcard \"${prefix}*/*/files/*/*\")"],
    [for prefix in local.dataset_path_prefixes : "(http.request.uri.path wildcard \"${prefix}spec_*/cv_*\" and not http.request.uri.path wildcard \"${prefix}*/*/*\")"],
    [for prefix in local.dataset_path_prefixes : "(http.request.uri.path wildcard \"${prefix}derived/ops_*/ocv_*/files/*\" and not http.request.uri.path wildcard \"${prefix}derived/*/*/files/*/*\")"],
    [for prefix in local.dataset_path_prefixes : "http.request.uri.path eq \"${prefix}heads\""],
  ))

  # Cloudflare's default cache key includes the Origin header
  # (https://developers.cloudflare.com/cache/how-to/cache-keys/). Set no custom
  # cache key that excludes it, or one origin's Access-Control-Allow-Origin
  # would reach another's pages.
  #
  # The website counts every keyed read against the key's account, so a read
  # with an API key, in Authorization or X-API-Key, must reach it. Header names
  # keep their case on HTTP/1.1, hence lower(). A truncated header list may have
  # dropped either header, so it counts as keyed.
  edge_cache_plain_request = "not http.request.headers.truncated and not any(lower(http.request.headers.names[*])[*] in {\"authorization\" \"x-api-key\"})"

  # GET only. Cloudflare answers an eligible HEAD from a cached GET and fetches
  # a cold one from the origin as a GET
  # (https://developers.cloudflare.com/cache/concepts/cache-behavior/), and the
  # Logpush job records GET only. So a cached HEAD would be counted nowhere, and
  # a cold one would write a delivery line for a body no client received.
  edge_cache_get = "http.request.method eq \"GET\""

  # wildcard ignores case, and the Logpush filter does not. This case-sensitive
  # test sends a read in another case to the website, whose request log records
  # it.
  edge_cache_logged_path = join(" or ", [for prefix in local.dataset_path_prefixes : "starts_with(http.request.uri.path, \"${prefix}\")"])
}

locals {
  edge_v2_path_match = "http.request.uri.path eq \"/v2\" or starts_with(http.request.uri.path, \"/v2/\")"

  # A component read with a credential goes to the origin: an unpublished
  # component answers its owner alone, and `owner=me` lists the caller's own.
  # Every other /v2 route marks public only a response that is the same for
  # every caller. A truncated header list counts as carrying a credential.
  edge_v2_component_keyed = "starts_with(http.request.uri.path, \"/v2/components\") and (http.request.headers.truncated or any(lower(http.request.headers.names[*])[*] in {\"authorization\" \"x-api-key\"}))"
}

# A revoked version is purged by its Cache-Tag (infra/dfo-prod/edge/README.md,
# "Revoking a dataset version"). A revocation cannot name the derived frames
# computed from it, so their files expire from the edge within 300 s.
#
# A read the cache answers never reaches the website, so the precondition
# refuses the rule unless the edge-logs stack's Logpush job exists, is enabled,
# and has delivered. Reading the job needs Logs Write on the zone
# (https://developers.cloudflare.com/logs/logpush/permissions/), so pull-request
# plans, whose token is read-only, set var.edge_cache_logpush_check to false.
data "cloudflare_logpush_jobs" "zone" {
  count = var.edge_cache_enabled && var.edge_cache_logpush_check ? 1 : 0

  zone_id = var.cloudflare_zone_id
}

locals {
  edge_logpush_dataset_reads = [
    for job in flatten(data.cloudflare_logpush_jobs.zone[*].result) : job
    if job.name == "dataset-reads" && job.dataset == "http_requests"
  ]
}

resource "cloudflare_ruleset" "cache" {
  count = var.edge_cache_enabled ? 1 : 0

  zone_id     = var.cloudflare_zone_id
  name        = "Cache"
  description = "Cache the website's dataset files, manifests, derived files and heads lookups for reads with no Authorization or X-API-Key header."
  kind        = "zone"
  phase       = "http_request_cache_settings"

  rules = concat([
    {
      ref         = "datasets_plain_reads"
      description = "Cache dataset files, dataset manifests, derived frame files and heads lookups (/datasets/heads, under either prefix) for requests with no Authorization or X-API-Key header, as the origin's Cache-Control says."
      expression  = "${local.edge_cache_get} and (${local.edge_cache_path_match}) and (${local.edge_cache_logged_path}) and ${local.edge_cache_plain_request}"
      action      = "set_cache_settings"
      action_parameters = {
        cache = true
        # Cloudflare's default TTL for the status code would otherwise cache a
        # response the website did not mark.
        edge_ttl = {
          mode = "bypass_by_default"
        }
        browser_ttl = {
          mode = "respect_origin"
        }
      }
    },
    ],
    # The edge stores nothing when a response has no Cache-Control.
    # status_code_ttl stores no 302 whatever its headers say, since its Location
    # is a signed storage URL, a credential.
    var.edge_v2_cache_enabled ? [
      {
        ref         = "v2_public_reads"
        description = "Cache /v2 GET responses as the API's Cache-Control says, except component reads with a credential and any 302."
        expression  = "${local.edge_cache_get} and (${local.edge_v2_path_match}) and not (${local.edge_v2_component_keyed})"
        action      = "set_cache_settings"
        action_parameters = {
          cache = true
          edge_ttl = {
            mode = "bypass_by_default"
            status_code_ttl = [
              {
                status_code = 302
                value       = -1
              },
            ]
          }
          browser_ttl = {
            mode = "respect_origin"
          }
        }
      },
  ] : [])

  # last_complete stays empty until the job's first push, so the cache rule
  # waits for an apply after a new job has delivered. last_error and
  # error_message are set while the job is failing and cleared by its next
  # successful push
  # (https://registry.terraform.io/providers/cloudflare/cloudflare/5.27.0/docs/data-sources/logpush_jobs).
  lifecycle {
    precondition {
      condition = !var.edge_cache_logpush_check || (
        length(local.edge_logpush_dataset_reads) == 1 &&
        try(local.edge_logpush_dataset_reads[0].enabled, false) == true &&
        try(length(local.edge_logpush_dataset_reads[0].last_complete) > 0, false) &&
        try(coalesce(local.edge_logpush_dataset_reads[0].last_error, ""), "") == "" &&
        try(coalesce(local.edge_logpush_dataset_reads[0].error_message, ""), "") == ""
      )
      error_message = "edge_cache_enabled needs exactly one dataset-reads Logpush job on the zone, enabled, with a delivered push, and with no last_error or error_message, which Cloudflare sets while the job is failing: apply the edge-logs stack with edge_logpush_bucket set, and confirm lines arrive with scripts/check-edge-logpush.sh first (infra/dfo-prod/edge-logs/README.md)."
    }
  }
}

# The create above fails when the zone already has an entrypoint ruleset for
# http_request_cache_settings. Check before the first apply
# (infra/dfo-prod/edge/README.md, "Before the first apply of the cache rule").
# When that check lists one, uncomment this block and put its id in place of
# <ruleset id>. The name and kind in the resource must then match the existing
# entrypoint, since a change would replace it.
# import {
#   to = cloudflare_ruleset.cache[0]
#   id = "zones/${var.cloudflare_zone_id}/<ruleset id>"
# }

# The OWASP Core Ruleset flags query-like text, which Studio and the data API
# carry, so its anomaly rule logs where it would block. Deployed through the API
# it runs every paranoia level, so the overrides leave level 1 alone and turn
# the rest off.
resource "cloudflare_ruleset" "managed_waf" {
  zone_id     = var.cloudflare_zone_id
  name        = "Managed WAF"
  description = "Cloudflare's managed rulesets."
  kind        = "zone"
  phase       = "http_request_firewall_managed"

  rules = [
    {
      ref         = "cloudflare_managed"
      description = "Run the Cloudflare Managed Ruleset."
      expression  = "true"
      action      = "execute"
      action_parameters = {
        id = local.cloudflare_managed_ruleset_id
      }
    },
    {
      ref         = "owasp_core_log"
      description = "Run the OWASP Core Ruleset at paranoia level 1, logging requests it would block."
      expression  = "true"
      action      = "execute"
      action_parameters = {
        id = local.owasp_core_ruleset_id
        overrides = {
          categories = [
            for level in [2, 3, 4] : {
              category = "paranoia-level-${level}"
              enabled  = false
            }
          ]
          rules = [
            {
              id     = local.owasp_anomaly_rule_id
              action = "log"
            },
          ]
        }
      }
    },
  ]
}
