# The two `/v2` settings the API reads whose value this stack chooses. The API
# serves `/v2` on every start, so no setting mounts it.
variable "v2_daily_limit_scale" {
  description = "Multiplies the daily limits per caller that the /v2 contract publishes (DFO_V2_DAILY_LIMIT_SCALE)."
  type        = number
  default     = 1
  nullable    = false

  validation {
    condition     = var.v2_daily_limit_scale >= 1 && var.v2_daily_limit_scale <= 1000 && floor(var.v2_daily_limit_scale) == var.v2_daily_limit_scale
    error_message = "Set v2_daily_limit_scale to a whole number from 1 to 1000."
  }
}

locals {
  # What every apis container that runs the application image carries. The
  # application skips components on a takedown while DFO_TAKEDOWN_COMPONENTS is
  # unset, and component writes are always on, so it is on in every environment.
  v2_container_env = merge({
    DFO_TAKEDOWN_COMPONENTS  = "true"
    DFO_V2_DAILY_LIMIT_SCALE = tostring(var.v2_daily_limit_scale)
  }, local.datasets_principal_env)

  # The general maintenance Job in production must fail purge preflight. Only
  # the dedicated takedown Job can read the zone credential.
  maintenance_edge_purge_env = (
    var.namespace == "dfo-v2" ? { DFO_EDGE_PURGE_DATASET_FILES = "false" } :
    var.namespace == "dfo-prod" ? { DFO_EDGE_PURGE_DATASET_FILES = "true" } : {}
  )
}

output "v2_container_env" {
  description = "The /v2 settings and the first-party accounts every apis container that runs the application image carries. scripts/apis-settings-parity.test.sh compares each container with it."
  value       = local.v2_container_env
}
