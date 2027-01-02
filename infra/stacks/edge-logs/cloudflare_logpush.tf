# Cloudflare Logpush of every edge request on the dataset read routes, cache
# hits included. The website's request log never sees a read Cloudflare answers
# from its cache, so these lines are the only record of those uses.
#
# Every Logpush API call needs Logs Write on the zone, reads included
# (https://developers.cloudflare.com/logs/logpush/permissions/), so this stack
# plans and applies only with the production environment's token, and no
# pull-request plan runs it.

locals {
  edge_logpush = var.edge_logpush_bucket != null

  # The paths as the browser sends them, before the website rewrites any.
  dataset_path_prefixes = ["/api/datasets/", "/api/v1/datasets/", "/api/legacy-search/datasets/", "/v2/datasets/"]

  edge_logpush_destination = "gs://${coalesce(var.edge_logpush_bucket, "unset")}/http_requests/{DATE}"

  # In lower case, as Cloudflare requires. The website proxy uses sec-fetch-site
  # to tell website reads from API reads.
  edge_logpush_request_headers = ["origin", "x-dfo-client", "sec-fetch-site"]

  # The Logpush filter has no case-insensitive operator, so the edge stack's
  # cache rule adds the same case-sensitive prefix test, and every dataset path
  # Cloudflare can answer from its cache is logged.
  edge_logpush_filter = jsonencode({
    where = {
      and = [
        { key = "ClientRequestMethod", operator = "eq", value = "GET" },
        { or = [for prefix in local.dataset_path_prefixes : { key = "ClientRequestPath", operator = "startsWith", value = prefix }] },
      ]
    }
  })

  edge_logpush_fields = [
    "EdgeStartTimestamp",
    "RayID",
    "ClientRequestMethod",
    "ClientRequestHost",
    "ClientRequestPath",
    "ClientRequestReferer",
    "ClientRequestUserAgent",
    "ClientIP",
    "ClientCountry",
    "CacheCacheStatus",
    "EdgeResponseStatus",
    "EdgeResponseBytes",
    "OriginResponseStatus",
    "RequestHeaders",
  ]
}

# The rule must have the expression "true", and it applies to every
# http_requests job on the zone
# (https://developers.cloudflare.com/logs/logpush/logpush-job/custom-fields/). A
# zone has one entrypoint ruleset per phase, so check for an existing one before
# the first apply (infra/dfo-prod/edge-logs/README.md, "Before the first
# apply").
resource "cloudflare_ruleset" "log_custom_fields" {
  count = local.edge_logpush ? 1 : 0

  zone_id     = var.cloudflare_zone_id
  name        = "Log custom fields"
  description = "Request headers Logpush adds to each http_requests line."
  kind        = "zone"
  phase       = "http_log_custom_fields"

  rules = [
    {
      ref         = "dataset_read_headers"
      description = "Log the Origin and X-DFO-Client request headers."
      expression  = "true"
      action      = "log_custom_field"
      action_parameters = {
        request_fields = [for name in local.edge_logpush_request_headers : { name = name }]
      }
    },
  ]
}

# Cloudflare writes ownership-challenge-<random>.txt to the destination and
# answers with its path. The job must present the token inside it, and every
# later plan reads the file.
#
# The token expires seven days after it is issued, but the challenge stays in
# state, so a job deleted outside Terraform is recreated with an expired token
# and the create fails. Terraform cannot tie the challenge to the job's
# recreation: replace_triggered_by fires on an update or a replacement and
# ignores a create, and a reference from the challenge to the job would be a
# cycle. Raising var.edge_logpush_challenge_generation replaces the challenge
# instead (infra/dfo-prod/edge-logs/README.md, "Renewing the ownership
# challenge").
resource "terraform_data" "edge_logpush_challenge_generation" {
  count = local.edge_logpush ? 1 : 0

  input = var.edge_logpush_challenge_generation
}

resource "cloudflare_logpush_ownership_challenge" "edge_logs" {
  count = local.edge_logpush ? 1 : 0

  zone_id          = var.cloudflare_zone_id
  destination_conf = local.edge_logpush_destination

  lifecycle {
    replace_triggered_by = [terraform_data.edge_logpush_challenge_generation[count.index]]
  }
}

data "google_storage_bucket_object_content" "edge_logpush_challenge" {
  count = local.edge_logpush ? 1 : 0

  bucket = var.edge_logpush_bucket
  name   = trimprefix(cloudflare_logpush_ownership_challenge.edge_logs[0].filename, "/")
}

resource "cloudflare_logpush_job" "dataset_reads" {
  count = local.edge_logpush ? 1 : 0

  zone_id             = var.cloudflare_zone_id
  name                = "dataset-reads"
  dataset             = "http_requests"
  enabled             = true
  destination_conf    = local.edge_logpush_destination
  ownership_challenge = trimspace(data.google_storage_bucket_object_content.edge_logpush_challenge[0].content)
  filter              = local.edge_logpush_filter

  # An update replaces output_options whole, so every option is set here. The
  # API's default timestamp format is unixnano.
  output_options = {
    output_type      = "ndjson"
    field_names      = local.edge_logpush_fields
    timestamp_format = "rfc3339"
    sample_rate      = 1
    cve_2021_44228   = false
  }

  depends_on = [cloudflare_ruleset.log_custom_fields]
}

output "edge_logpush_job_id" {
  description = "Id of the Logpush job that writes dataset-read request lines, or null while edge_logpush_bucket is unset."
  value       = one(cloudflare_logpush_job.dataset_reads[*].id)
}
