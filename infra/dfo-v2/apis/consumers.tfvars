# Runs every /v2 route group on the v2 deployment for its consumers: service,
# datasets, jobs, search, graph and components. Layer it after readonly.tfvars,
# which keeps the graph dev's and read-only. Datasets, components, shares and
# their files live in this project's own Postgres and buckets.
#
# Identity version 2 declares POST /v2/datasets, keeping lets a snapshot share
# keep its versions, and answer shares let the website's search page share a v2
# answer. Components are writable, which needs component takedown, account
# authority and the recover and reconcile schedules. Each overlay restates the
# whole map, so the last one layered wins.
#
# The map equals the one production turns on (../../dfo-prod/apis/v2-on.tfvars)
# except DFO_V2_DEFINITION_ROWS and DFO_V2_LIVE_SLOT_PASS, which each need a
# maintenance Job run first. See README.md, "Settings that need a Job run
# first". scripts/apis-settings-parity.test.sh fails on any other difference.
#
# The operator supplies three values as TF_VARs on every plan, and the plan
# fails without them: token_verify_keys_version, datasets_takedown_image and
# datasets_takedown_operators. See README.md, "Consumer mounts".
v2_settings = {
  DFO_V2_MOUNT_SERVICE      = "true"
  DFO_V2_MOUNT_DATASETS     = "true"
  DFO_V2_MOUNT_JOBS         = "true"
  DFO_V2_MOUNT_SEARCH       = "true"
  DFO_V2_MOUNT_GRAPH        = "true"
  DFO_V2_MOUNT_COMPONENTS   = "true"
  DFO_V2_COMPONENT_WRITES   = "true"
  DFO_V2_IDENTITY           = "true"
  DFO_V2_KEEPING            = "true"
  DFO_V2_DEFINITION_ROWS    = "false"
  DFO_V2_ANSWER_MEMO        = "false"
  DFO_V2_LIVE_SLOT_PASS     = "false"
  DFO_V2_ANSWER_SHARES      = "true"
  DFO_EMIT_V2_PATHS         = "true"
  DFO_TAKEDOWN_COMPONENTS   = "true"
  DFO_SEARCH_CACHE_LAYERS   = "reduced"
  DFO_ADMISSION             = "classes"
  DATASETS_PRINCIPAL_SOURCE = "account"
}

datasets_recover_schedule_enabled              = true
datasets_reconcile_slot_holds_schedule_enabled = true

# The API's own Cloud Run origin (../ai dfo_apis_url, ../website
# search_api_base), the audience both callers mint their Google ID token for.
datasets_service_token_audience = "https://dfo-v2-apis-950587840944.northamerica-northeast1.run.app"

# The runtime accounts the ../ai and ../website roots create. Under account
# authority they alone hold the publish, pin, refresh and component account
# grants.
isolated_service_accounts = {
  website = "dfo-v2-website-run@v2-fin-observatory.iam.gserviceaccount.com"
  ai      = "dfo-v2-ai-run@v2-fin-observatory.iam.gserviceaccount.com"
}

# The v2 website, which serves the links the API renders into downloads,
# citations and shares.
dfo_public_site_url = "https://dfo-v2-website-950587840944.northamerica-northeast1.run.app"

# The browser origins a /v2 POST may come from (routes 4 and 8 and /v2/mcp
# refuse any other Origin 403), which the website's gateway forwards: the v2
# website, and the local address `gcloud run services proxy` serves it on for
# testers. The same list is the CORS allow-list the API answers every mounted
# surface with.
dfo_cors_origins = "https://dfo-v2-website-950587840944.northamerica-northeast1.run.app,http://localhost:8080,http://127.0.0.1:8080"

# Lets the API's runtime account, which the maintenance Job runs as, read the
# analysis frames of ../ai (roles/storage.objectViewer on
# v2-fin-observatory-ai-materialisation-store). The cutover rehearsal's
# `admin cited-frames-gate` and `admin backfill-cited-frames` runs read them,
# and nothing else needs the grant. ../ai creates the bucket, so it applies
# first. Delete this setting once the rehearsal no longer needs those runs.
datasets_backfill_reads_ai_frames = true
