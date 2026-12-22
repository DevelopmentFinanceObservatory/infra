# Mounts the /v2 service, datasets, jobs and search routes, with identity
# version 2, keeping and the recover schedule, for a run of the consumers
# against one v2 deployment. Layer it after readonly.tfvars. Identity version
# 2 declares POST /v2/datasets, keeping lets a share write dispatch its pass
# job, and recover re-dispatches a job whose instance died. Answer shares let
# the website's search page share a v2 answer. Each overlay restates the whole
# map, so the last one layered wins.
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
  DFO_V2_ANSWER_SHARES      = "true"
  DFO_EMIT_V2_PATHS         = "false"
  DFO_TAKEDOWN_COMPONENTS   = "false"
  DFO_SEARCH_CACHE_LAYERS   = "all"
  DFO_ADMISSION             = "modules"
  DATASETS_PRINCIPAL_SOURCE = "secret"
}

datasets_recover_schedule_enabled = true

# The browser origins a /v2 POST may come from (routes 4 and 8 and /v2/mcp
# refuse any other Origin 403), which the website's gateway forwards: the v2
# website, and the local address `gcloud run services proxy` serves it on for
# testers. The same list is the CORS allow-list the API answers every mounted
# surface with.
dfo_cors_origins = "https://dfo-v2-website-950587840944.northamerica-northeast1.run.app,http://localhost:8080,http://127.0.0.1:8080"

