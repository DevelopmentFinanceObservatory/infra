# The API behind an address of its own, whose load balancer is
# infra/dfo-v2/edge, and the API's own check of API keys. Both are off by
# default.

variable "public_edge" {
  description = "Serve the API through its own load balancer. Cloud Run stops checking callers and refuses its run.app URL, and the application checks each caller itself (DFO_PUBLIC_EDGE). Every service that calls the run.app URL must first move to the new address (infra/dfo-v2/edge/README.md)."
  type        = bool
  default     = false

  validation {
    condition     = !var.public_edge || var.namespace == "dfo-v2"
    error_message = "Only the v2 environment has an address of its own to test."
  }

  validation {
    condition     = !var.public_edge || lookup(var.v2_settings, "DATASETS_PRINCIPAL_SOURCE", "secret") == "account"
    error_message = "Behind its own address the API tells our services from outsiders by their service accounts, so set DATASETS_PRINCIPAL_SOURCE to account."
  }

  validation {
    condition     = !var.public_edge || !var.allow_unauthenticated
    error_message = "public_edge opens Cloud Run to the load balancer alone, so leave allow_unauthenticated false."
  }

  validation {
    condition     = !var.public_edge || var.exclude_query_string_logs
    error_message = "Set exclude_query_string_logs before public_edge, so no request line from the address is stored with its query string."
  }

  validation {
    condition     = !var.public_edge || lookup(var.v2_settings, "DFO_TAKEDOWN_COMPONENTS", "false") == "true"
    error_message = "A dataset takedown purges the edge only with DFO_TAKEDOWN_COMPONENTS on, so set it before public_edge."
  }

  # This sits here because v2_settings, read above, reads the purge variables,
  # so a check of public_edge on either would be a cycle.
  validation {
    condition = (
      var.namespace == "dfo-prod" ||
      (var.datasets_edge_purge_token_version == null && var.datasets_edge_purge_zone_id == null) ||
      (var.public_edge && var.datasets_edge_purge_token_version != null && var.datasets_edge_purge_zone_id != null)
    )
    error_message = "Outside production only the API's own address is cached at the edge, so set datasets_edge_purge_token_version and datasets_edge_purge_zone_id together, and only with public_edge."
  }
}

variable "exclude_query_string_logs" {
  description = "Leave out of Cloud Logging's _Default sink each Cloud Run request line of the API whose URL or referer has a query string. Turn it on before the API's address resolves, since requests can arrive from then on."
  type        = bool
  default     = false
}

variable "api_keys" {
  description = "How the API checks an API key itself: the website's signed-tag secret and its pinned version, and the website's HTTPS origin, which the API asks for a key's account. The version must be the one the website mounts. Null leaves every key to the website."
  type = object({
    tag_secret_id      = string
    tag_secret_version = string
    issuer_url         = string
  })
  default = null

  validation {
    condition = var.api_keys == null || (
      can(regex("^[1-9][0-9]*$", var.api_keys.tag_secret_version)) &&
      can(regex("^https://[^/?#]+$", var.api_keys.issuer_url))
    )
    error_message = "Pin tag_secret_version to a number, and give issuer_url as a bare HTTPS origin."
  }
}

locals {
  apis_ingress = var.public_edge ? "INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER" : "INGRESS_TRAFFIC_ALL"
  public_address_env = merge(
    var.public_edge ? { DFO_PUBLIC_EDGE = "true" } : {},
    var.api_keys == null ? {} : { DFO_API_KEY_ISSUER_URL = var.api_keys.issuer_url },
  )
  api_key_secret_env = {
    for keys in var.api_keys[*] :
    "API_KEY_TAG_SECRETS" => { secret_id = keys.tag_secret_id, version = keys.tag_secret_version }
  }
}

# Cloud Run writes a log line of its own for each request, with the whole URL.
# At a public address the query string holds whatever a stranger typed, and the
# referer can hold the query string of the page the request came from, so a line
# where either has one is not stored. The API logs every request itself without
# the query, and log-based metrics still count a line this leaves out.
resource "google_logging_project_exclusion" "public_query_strings" {
  count = var.exclude_query_string_logs ? 1 : 0

  name        = "${var.namespace}-apis-query-strings"
  project     = var.project_id
  description = "Cloud Run request lines of the API whose URL or referer has a query string."
  filter      = <<-EOT
    resource.type="cloud_run_revision"
    resource.labels.service_name="${module.apis_service.service_name}"
    log_id("run.googleapis.com/requests")
    (httpRequest.requestUrl:"?" OR httpRequest.referer:"?")
  EOT
}
