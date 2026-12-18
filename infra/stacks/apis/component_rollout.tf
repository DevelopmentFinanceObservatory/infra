variable "v2_mount_graph" {
  description = "Mount the v2 Graph routes after the Graph surface and required graph publication are available."
  type        = bool
  default     = false
}

variable "v2_mount_components" {
  description = "Mount the v2 component readers and enable periodic legacy mapping after the Step 6 migrations."
  type        = bool
  default     = false

  validation {
    condition = !var.v2_mount_components || (
      !var.use_dev_mixer && var.token_verify_keys_version != null
    )
    error_message = "Mount the components after leaving readonly replay and publishing the verifier key set."
  }
}

variable "v2_component_writes" {
  description = "Enable durable component writes, live component job creation and daily refresh. Leave off until the issuer, accounts, worker and rollback have been verified."
  type        = bool
  default     = false

  validation {
    condition = !var.v2_component_writes || (
      var.v2_mount_components && var.takedown_components &&
      var.datasets_principal_source == "account" &&
      var.datasets_recover_schedule_enabled &&
      var.datasets_reconcile_slot_holds_schedule_enabled &&
      (var.namespace != "dfo-v2" || var.isolated_service_accounts.website != null)
    )
    error_message = "Component writes require mounted readers, component takedown, website account authority and the recover and reconcile schedules."
  }
}

variable "takedown_components" {
  description = "Walk v2 components and pages on takedown, independently of serving or creating new components."
  type        = bool
  default     = false

  validation {
    condition     = !var.takedown_components || !var.use_dev_mixer
    error_message = "Component takedown cannot run while the isolated environment reads the dev mixer."
  }
}

locals {
  v2_component_write_env = var.v2_component_writes ? { DFO_V2_COMPONENT_WRITES = "true" } : {}
  v2_api_mount_env = merge(
    var.v2_mount_graph ? { DFO_V2_MOUNT_GRAPH = "true" } : {},
    var.v2_mount_components ? { DFO_V2_MOUNT_COMPONENTS = "true" } : {},
  )
  v2_component_maintenance_env = merge(
    var.v2_mount_components ? { DFO_V2_MOUNT_COMPONENTS = "true" } : {},
    var.takedown_components ? { DFO_TAKEDOWN_COMPONENTS = "true" } : {},
    var.namespace == "dfo-v2" ? { DFO_EDGE_PURGE_DATASET_FILES = "false" } : {},
    local.v2_component_write_env,
  )
}
