locals {
  # Every setting this stack renders for the API that turns a v2 behaviour on
  # or changes a Step 6 authority. var.v2_settings must name each one, so every
  # environment's tfvars shows the whole list with its value.
  v2_flag_settings = [
    "DFO_V2_MOUNT_SERVICE",
    "DFO_V2_MOUNT_DATASETS",
    "DFO_V2_MOUNT_JOBS",
    "DFO_V2_MOUNT_SEARCH",
    "DFO_V2_MOUNT_GRAPH",
    "DFO_V2_MOUNT_COMPONENTS",
    "DFO_V2_COMPONENT_WRITES",
    "DFO_V2_IDENTITY",
    "DFO_V2_KEEPING",
    "DFO_V2_DEFINITION_ROWS",
    "DFO_V2_ANSWER_MEMO",
    "DFO_V2_LIVE_SLOT_PASS",
    "DFO_V2_ANSWER_SHARES",
    "DFO_EMIT_V2_PATHS",
    "DFO_TAKEDOWN_COMPONENTS",
  ]
  v2_choice_settings = {
    DFO_SEARCH_CACHE_LAYERS   = ["all", "reduced"]
    DFO_ADMISSION             = ["modules", "classes"]
    DATASETS_PRINCIPAL_SOURCE = ["secret", "account"]
  }
  v2_count_settings  = ["DFO_V2_DAILY_LIMIT_SCALE"]
  v1_route_groups    = toset(["datasets", "graph", "components", "share-writes", "share-slots", "search"])
  v1_route_timestamp = "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$"
  v1_notices_env = {
    V1_ROUTE_NOTICES = jsonencode({
      for group, notice in var.v1_route_notices : group => merge(
        { deprecated_at = notice.deprecated_at },
        notice.sunset_at == null ? {} : { sunset_at = notice.sunset_at },
      )
    })
  }
}

variable "v1_route_notices" {
  description = "Version 1 route groups that GET /v2 lists under deprecations, each once it has a sunset. The same value as v1_route_notices of the website root, which sends the headers. An empty map lists none."
  type = map(object({
    deprecated_at = string
    sunset_at     = optional(string)
  }))
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      for group, notice in var.v1_route_notices :
      contains(local.v1_route_groups, group) &&
      can(regex(local.v1_route_timestamp, notice.deprecated_at)) &&
      can(timecmp(notice.deprecated_at, notice.deprecated_at)) &&
      (notice.sunset_at == null ? true : (
        can(regex(local.v1_route_timestamp, notice.sunset_at)) &&
        try(timecmp(notice.sunset_at, notice.deprecated_at) >= 0, false)
      ))
    ])
    error_message = "Use known version 1 groups and UTC YYYY-MM-DDTHH:MM:SSZ dates with sunset at or after deprecation."
  }
}

variable "v2_settings" {
  description = <<-EOT
    The API's v2 and Step 6 settings, rendered verbatim as environment
    variables on the API service. The map names every setting in
    component_rollout.tf's locals, each flag as "true" or "false".
    DFO_V2_MOUNT_SERVICE, _DATASETS, _JOBS, _SEARCH, _GRAPH and _COMPONENTS
    mount the /v2 route groups. DFO_V2_COMPONENT_WRITES turns on durable
    component writes, live component jobs and daily refresh.
    DFO_V2_IDENTITY, DFO_V2_KEEPING, DFO_V2_DEFINITION_ROWS,
    DFO_V2_ANSWER_MEMO and DFO_V2_LIVE_SLOT_PASS turn on identity version 2,
    v2 version keeping, definition rows, the shared answer memo and the live
    share slot pass. DFO_V2_ANSWER_SHARES lets the v1 share create accept an
    answer body, with the search and datasets mounts and DFO_V2_KEEPING on. DFO_EMIT_V2_PATHS emits v2 paths once their readers
    serve. DFO_TAKEDOWN_COMPONENTS walks v2 components and pages on takedown.
    DFO_SEARCH_CACHE_LAYERS is "all" or "reduced", DFO_ADMISSION "modules" or
    "classes", and DATASETS_PRINCIPAL_SOURCE "secret" or "account".
    DFO_V2_DAILY_LIMIT_SCALE multiplies the daily limits per caller that the
    /v2 contract publishes, from "1" to "1000".
    The datasets worker and every apis Job that runs the application image
    receive the same map.
  EOT
  type        = map(string)
  nullable    = false

  validation {
    condition = (
      toset(keys(var.v2_settings)) ==
      toset(concat(local.v2_flag_settings, keys(local.v2_choice_settings), local.v2_count_settings))
    )
    error_message = "Name every v2 setting in component_rollout.tf's locals, and no other, in v2_settings."
  }

  validation {
    condition = alltrue([
      for name, value in var.v2_settings :
      contains(lookup(local.v2_choice_settings, name, ["true", "false"]), value)
      if !contains(local.v2_count_settings, name)
    ])
    error_message = "Set each v2 flag to \"true\" or \"false\", and each choice to one of its listed values."
  }

  validation {
    condition = alltrue([
      for name in local.v2_count_settings :
      can(regex("^([1-9][0-9]{0,2}|1000)$", lookup(var.v2_settings, name, "1")))
    ])
    error_message = "Set DFO_V2_DAILY_LIMIT_SCALE to a whole number from \"1\" to \"1000\"."
  }

  validation {
    condition = lookup(var.v2_settings, "DATASETS_PRINCIPAL_SOURCE", "secret") != "account" || (
      var.datasets_service_token_audience != null
    )
    error_message = "Account authority for DATASETS_PRINCIPAL_SOURCE requires datasets_service_token_audience."
  }

  validation {
    condition     = lookup(var.v2_settings, "DFO_V2_MOUNT_COMPONENTS", "false") != "true" || var.token_verify_keys_version != null
    error_message = "Mount the components after publishing the verifier key set and setting token_verify_keys_version."
  }

  validation {
    condition = lookup(var.v2_settings, "DFO_V2_COMPONENT_WRITES", "false") != "true" || (
      lookup(var.v2_settings, "DFO_V2_MOUNT_COMPONENTS", "false") == "true" &&
      lookup(var.v2_settings, "DFO_TAKEDOWN_COMPONENTS", "false") == "true" &&
      lookup(var.v2_settings, "DATASETS_PRINCIPAL_SOURCE", "secret") == "account" &&
      var.datasets_recover_schedule_enabled &&
      var.datasets_reconcile_slot_holds_schedule_enabled &&
      (var.namespace != "dfo-v2" || var.isolated_service_accounts.website != null)
    )
    error_message = "Component writes require mounted readers, component takedown, website account authority and the recover and reconcile schedules."
  }

  validation {
    condition = (
      lookup(var.v2_settings, "DFO_V2_MOUNT_DATASETS", "false") != "true" &&
      lookup(var.v2_settings, "DFO_V2_MOUNT_JOBS", "false") != "true" &&
      lookup(var.v2_settings, "DFO_V2_KEEPING", "false") != "true"
    ) || var.datasets_recover_schedule_enabled
    error_message = "DFO_V2_MOUNT_DATASETS, DFO_V2_MOUNT_JOBS and DFO_V2_KEEPING require datasets_recover_schedule_enabled, so recover re-dispatches a job whose instance died and copies the files of a v2 version whose keep stalled."
  }

  validation {
    condition = lookup(var.v2_settings, "DFO_TAKEDOWN_COMPONENTS", "false") != "true" || (
      var.datasets_takedown_image != null &&
      (var.namespace != "dfo-prod" || (var.datasets_edge_purge_token_version != null && var.datasets_edge_purge_zone_id != null))
    )
    error_message = "Takedown requires datasets_takedown_image, and in production a Cloudflare token version and zone."
  }

  validation {
    condition = lookup(var.v2_settings, "DFO_V2_ANSWER_SHARES", "false") != "true" || (
      lookup(var.v2_settings, "DFO_V2_MOUNT_SEARCH", "false") == "true" &&
      lookup(var.v2_settings, "DFO_V2_MOUNT_DATASETS", "false") == "true" &&
      lookup(var.v2_settings, "DFO_V2_KEEPING", "false") == "true"
    )
    error_message = "Answer shares require the search and datasets mounts and DFO_V2_KEEPING."
  }

  validation {
    condition = lookup(var.v2_settings, "DFO_V2_ANSWER_MEMO", "false") != "true" || (
      var.project_id == "v2-fin-observatory" && !var.allow_unauthenticated &&
      var.search_measurement && (var.graph_release_enabled || var.use_dev_mixer) && var.graph_release_coverage && var.graph_release_origin
    )
    error_message = "The Step 1 memo requires a private v2 API with request metrics, published serving views and either an active release builder or the read-only dev mixer."
  }
}

locals {
  # What every apis container that runs the application image carries: the
  # whole map and the principal group.
  v2_container_env = merge(var.v2_settings, local.datasets_principal_env)

  v2_on = { for name in local.v2_flag_settings : name => var.v2_settings[name] == "true" }

  # The general maintenance Job in production must fail purge preflight. Only
  # the dedicated takedown Job can read the zone credential.
  maintenance_edge_purge_env = merge(
    var.namespace == "dfo-v2" ? { DFO_EDGE_PURGE_DATASET_FILES = "false" } : {},
    var.namespace == "dfo-prod" && local.v2_on.DFO_TAKEDOWN_COMPONENTS ? { DFO_EDGE_PURGE_DATASET_FILES = "true" } : {},
  )
}

output "v2_container_env" {
  description = "The v2 settings and principal group every apis container that runs the application image carries. scripts/apis-settings-parity.test.sh compares each container with it."
  value       = local.v2_container_env
}

output "v2_settings" {
  description = "The v2 settings as the environment's tfvars give them. scripts/apis-settings-parity.test.sh checks that every container carries each entry."
  value       = var.v2_settings
}
