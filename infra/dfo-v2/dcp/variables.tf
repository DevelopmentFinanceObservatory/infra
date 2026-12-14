variable "serving" {
  description = "Set only after the sanitized snapshot, matching artifact metadata, isolated key versions and DFO mixer image are available."
  type = object({
    image            = string
    key_version      = number
    maps_key_version = number
  })
  default = null
  validation {
    condition = var.serving == null ? true : (
      can(regex("^northamerica-northeast1-docker[.]pkg[.]dev/v2-fin-observatory/datacommons/dfo-services-image@sha256:[0-9a-f]{64}$", var.serving.image)) &&
      can(regex("^[1-9][0-9]*$", tostring(var.serving.key_version))) &&
      can(regex("^[1-9][0-9]*$", tostring(var.serving.maps_key_version)))
    )
    error_message = "Use an isolated DCP image pinned by digest and positive numeric versions for both v2-only keys."
  }
}

# The shared storage and database files take their coordinates as inputs.
# A mistaken dev or production variable file must fail at plan time.
variable "project_id" {
  type    = string
  default = "v2-fin-observatory"
  validation {
    condition = (
      var.project_id == "v2-fin-observatory" &&
      var.region == "northamerica-northeast1" &&
      var.namespace == "dfo-v2" &&
      var.stateful_deletion_protection &&
      var.storage_artifacts_bucket_name == "dfo-v2-dc-artifacts-v2-fin-observatory" &&
      var.datasets_working_bucket_name == "v2-fin-observatory-datasets-working" &&
      var.datasets_pinned_bucket_name == "v2-fin-observatory-datasets-pinned" &&
      length(var.datasets_cors_origins) == 0 &&
      var.platform_postgres_instance_name == "dfo-v2-platform-postgres" &&
      var.platform_postgres_connection_name == "v2-fin-observatory:northamerica-northeast1:dfo-v2-platform-postgres" &&
      var.datasets_database_name == "datasets" &&
      var.presentation_database_name == "presentation"
    )
    error_message = "Use only the dedicated v2 project and its protected stores."
  }
}
variable "region" {
  type    = string
  default = "northamerica-northeast1"
}
variable "namespace" {
  type    = string
  default = "dfo-v2"
}
variable "stateful_deletion_protection" {
  type    = bool
  default = true
}
variable "storage_artifacts_bucket_name" {
  type    = string
  default = "dfo-v2-dc-artifacts-v2-fin-observatory"
}
