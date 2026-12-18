# Mounts the /v2 service, datasets, jobs and search routes, with identity
# version 2, keeping and the recover schedule, for a run of the consumers
# against one v2 deployment. Layer it after readonly.tfvars. Identity version
# 2 declares POST /v2/datasets, keeping lets a share write dispatch its pass
# job, and recover re-dispatches a job whose instance died. Each overlay
# restates the whole map, so the last one layered wins.
v2_settings = {
  DFO_V2_MOUNT_SERVICE      = "true"
  DFO_V2_MOUNT_DATASETS     = "true"
  DFO_V2_MOUNT_JOBS         = "true"
  DFO_V2_MOUNT_SEARCH       = "true"
  DFO_V2_MOUNT_GRAPH        = "false"
  DFO_V2_MOUNT_COMPONENTS   = "false"
  DFO_V2_COMPONENT_WRITES   = "false"
  DFO_V2_IDENTITY           = "true"
  DFO_V2_KEEPING            = "true"
  DFO_V2_DEFINITION_ROWS    = "false"
  DFO_V2_ANSWER_MEMO        = "false"
  DFO_V2_LIVE_SLOT_PASS     = "false"
  DFO_V2_ANSWER_SHARES      = "false"
  DFO_EMIT_V2_PATHS         = "false"
  DFO_TAKEDOWN_COMPONENTS   = "false"
  DFO_SEARCH_CACHE_LAYERS   = "all"
  DFO_ADMISSION             = "modules"
  DATASETS_PRINCIPAL_SOURCE = "secret"
}

datasets_recover_schedule_enabled = true
