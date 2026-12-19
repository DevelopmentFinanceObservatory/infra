# Supply the published token verifier version, isolated website runtime and
# matching Cloud Run audience separately. Use the native v2 data configuration.
datasets_recover_schedule_enabled              = true
datasets_reconcile_slot_holds_schedule_enabled = true
v2_settings = {
  DFO_V2_MOUNT_SERVICE      = "false"
  DFO_V2_MOUNT_DATASETS     = "false"
  DFO_V2_MOUNT_JOBS         = "false"
  DFO_V2_MOUNT_SEARCH       = "false"
  DFO_V2_MOUNT_GRAPH        = "true"
  DFO_V2_MOUNT_COMPONENTS   = "true"
  DFO_V2_COMPONENT_WRITES   = "false"
  DFO_V2_IDENTITY           = "false"
  DFO_V2_KEEPING            = "false"
  DFO_V2_DEFINITION_ROWS    = "false"
  DFO_V2_ANSWER_MEMO        = "false"
  DFO_V2_LIVE_SLOT_PASS     = "false"
  DFO_V2_ANSWER_SHARES      = "false"
  DFO_EMIT_V2_PATHS         = "false"
  DFO_TAKEDOWN_COMPONENTS   = "true"
  DFO_SEARCH_CACHE_LAYERS   = "all"
  DFO_ADMISSION             = "modules"
  DATASETS_PRINCIPAL_SOURCE = "secret"
}
