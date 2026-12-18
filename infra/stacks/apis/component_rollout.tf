variable "dfo_emit_v2_paths" {
  description = "Emit equivalent v2 paths after confirming the destination readers are serving."
  type        = bool
  default     = false
}

variable "dfo_admission" {
  description = "Request admission mode. Keep modules until class admission has been compared."
  type        = string
  default     = "modules"

  validation {
    condition     = contains(["modules", "classes"], var.dfo_admission)
    error_message = "Use modules or classes for dfo_admission."
  }
}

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
    condition = !var.takedown_components || (
      !var.use_dev_mixer &&
      var.datasets_takedown_image != null &&
      length(var.datasets_takedown_operators) > 0 &&
      (var.namespace != "dfo-prod" || (var.datasets_edge_purge_token_version != null && var.datasets_edge_purge_zone_id != null))
    )
    error_message = "Takedown requires native data, a dedicated Job image and operators, and in production a Cloudflare token version and zone."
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
    # Production invocations of the general Job must fail purge preflight.
    # Only the dedicated Job can read the zone credential.
    var.namespace == "dfo-v2" ? { DFO_EDGE_PURGE_DATASET_FILES = "false" } : {},
    var.namespace == "dfo-prod" && var.takedown_components ? { DFO_EDGE_PURGE_DATASET_FILES = "true" } : {},
    local.v2_component_write_env,
  )
}
