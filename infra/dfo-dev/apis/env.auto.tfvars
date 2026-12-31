# Values for this environment that the shared stack code in
# infra/stacks/apis declares with no default.
project_id                          = "dev-fin-observatory"
region                              = "northamerica-northeast1"
namespace                           = "dfo-dev"
cloudsql_login_role_id              = "dfoDevApisCloudsqlLoginOnly"
search_graph_base                   = "https://dfo-dev-dc-datacommons-service-zms5lj4zhq-nn.a.run.app"
datasets_graph_base_url             = "https://dfo-dev-dc-datacommons-service-zms5lj4zhq-nn.a.run.app/core/api"
datasets_sdmx_base_url              = "https://dfo-dev-dc-datacommons-service-zms5lj4zhq-nn.a.run.app/core/api"
graph_dcp_base_url                  = "https://dfo-dev-dc-datacommons-service-zms5lj4zhq-nn.a.run.app/core/api"
dfo_public_site_url                 = "https://dfo-dev-website-staging-zms5lj4zhq-nn.a.run.app" # website output staging_service_url
datacommons_service_name            = "dfo-dev-dc-datacommons-service"
datasets_working_bucket_name        = "dev-fin-observatory-datasets-working"
datasets_pinned_bucket_name         = "dev-fin-observatory-datasets-pinned"
platform_postgres_instance_name     = "dfo-dev-platform-postgres"
platform_postgres_connection_name   = "dev-fin-observatory:northamerica-northeast1:dfo-dev-platform-postgres"
datasets_database_name              = "datasets"
presentation_database_name          = "presentation"
datasets_migrator_secret_id         = "projects/dev-fin-observatory/secrets/dfo-dev-datasets-migrator-password"
presentation_migrator_secret_id     = "projects/dev-fin-observatory/secrets/dfo-dev-presentation-migrator-password"
platform_psc_service_attachment_uri = "projects/fd56baf1868cc60d9p-tp/regions/northamerica-northeast1/serviceAttachments/a-bbd723248b19-psc-service-attachment-e2be3e641f3b4eba"
platform_dns_name                   = "bbd723248b19.3niso0mm9bket.northamerica-northeast1.sql.goog"
dc_spanner_connection_id            = "dfo_dev_dc_spanner_connection"
dc_spanner_instance_id              = "dfo-dev-dc-instance"
dc_spanner_database_id              = "dfo-dev-dc-db"
datasets_migrator_db_user           = "dfo-dev-datasets-migrator"
presentation_migrator_db_user       = "dfo-dev-presentation-migrator"

# Off so destroys and replaces stay unblocked.
stateless_deletion_protection = false

# False refuses anonymous callers. Each caller sends an ID token minted as an
# identity holding run.invoker; see "Caller authentication" in
# infra/dfo-dev/apis/README.md. Developers without a project role that carries
# run.routes.invoke get invoker and viewer grants through the invokers object
# of dfo-dev-apis-principals.
allow_unauthenticated = false

# Unpauses the graph release builder's Scheduler trigger and enables its
# alert policies. The deployed dfo-apis image carries graph_release.job.
graph_release_enabled = true

# The release job verifies these against the candidate image before traffic moves.
graph_reader_formats = { release = 6, catalogue = 8 }

# The builder has published in dev, so the apis service and datasets worker
# load the release.
graph_release_serving = true

# The apis service, datasets worker and search catalogue job serve the code
# index and coverage from the release.
graph_release_coverage = true

# The origin catalogue is read from the release as well.
graph_release_origin = true

# Jev binds every query, with Gemini as its fallback.
# The key is the hand-made dfo-dev-typesafe-api-key secret.
search_binder = "jev"

# The graph release builder starts the search catalogue job after each
# publish and the deploy after each deploy, so no Scheduler tick or
# heartbeat alert runs.
search_catalogue_tick = false

# One Gemini key per caller, each from dev-fin-observatory.
gemini_api_key_secret_id                  = "dfo-dev-apis-gemini-api-key"
search_catalogue_gemini_api_key_secret_id = "dfo-dev-search-catalogue-gemini-api-key"
# The shared key the service and the Job mounted before. Revisions from then
# still mount it, so both identities keep access until the rollback window
# passes.
gemini_api_key_retained_secret_ids = ["dfo-dev-gemini-api-key"]

# The publish and recipe routes refuse a version 1 recipe the rewrite cannot
# bring to version 2. Strict analysis reads are on: the analysis route refuses
# with recipe_not_migrated a derived root whose recipe is not stored in format 2.
datasets_recipe_write_fence                 = true
datasets_analysis_refuse_unmigrated_recipes = true

# The reference gate's accepted exceptions, a pinned-bucket object at one
# generation.
datasets_reference_gate_accepts_uri = "gs://dev-fin-observatory-datasets-pinned/reference-gate/accepts-20261202T074303Z.txt#1796197553736488"

# The search query parser service (parser_service.tf): the exp9 image built
# from DevelopmentFinanceObservatory/search-parser's deploy/serve/Dockerfile,
# pinned by digest. model is the id that image's /health reports. A new image
# follows README "Search query parser" steps 2 to 4.
parser_service = {
  image = "northamerica-northeast1-docker.pkg.dev/dev-fin-observatory/search-parser/parser-serve@sha256:9aad2a5ef92e7d369d226137f1835836d592c234c8c0bb8f61425a2d1f5f37a0"
  model = "exp9-D-all-Q8_0+exp9-D-all-65k-Q8_0"
}

# The API's own Cloud Run origin (../ai dfo_apis_url, ../website
# search_api_base), the audience each caller mints its Google ID token for.
# While DATASETS_PRINCIPAL_SOURCE below is "secret" the API only logs the
# account a token names.
datasets_service_token_audience = "https://dfo-dev-apis-zms5lj4zhq-nn.a.run.app"

# The maintenance Job's five-minute recover and daily reconcile-slot-holds
# runs. An apis image without the tasks fails each run on the task name, so
# these wait for the first image that has them (README.md, "Order of the
# account switch").
datasets_recover_schedule_enabled              = false
datasets_reconcile_slot_holds_schedule_enabled = false

# The website's origin (../website website_url). The API refuses a /v2 POST from
# an Origin this list lacks, and answers every mounted surface's CORS requests
# from it.
dfo_cors_origins = "https://dfo-dev-website-staging-zms5lj4zhq-nn.a.run.app"

# Every v2 setting this stack renders for the API, all off. A merge to dev
# applies this file, so DATASETS_PRINCIPAL_SOURCE goes to "account" in an edit
# of its own, once no caller sends only a shared secret (README.md, "Callers
# that `account` refuses" and "Order of the account switch").
v2_settings = {
  DFO_V2_MOUNT_SERVICE      = "false"
  DFO_V2_MOUNT_DATASETS     = "false"
  DFO_V2_MOUNT_JOBS         = "false"
  DFO_V2_MOUNT_SEARCH       = "false"
  DFO_V2_MOUNT_GRAPH        = "false"
  DFO_V2_MOUNT_COMPONENTS   = "false"
  DFO_V2_COMPONENT_WRITES   = "false"
  DFO_V2_IDENTITY           = "false"
  DFO_V2_KEEPING            = "false"
  DFO_V2_DEFINITION_ROWS    = "false"
  DFO_V2_ANSWER_MEMO        = "false"
  DFO_V2_LIVE_SLOT_PASS     = "false"
  DFO_V2_ANSWER_SHARES      = "false"
  DFO_V2_DAILY_LIMIT_SCALE  = "1"
  DFO_EMIT_V2_PATHS         = "false"
  DFO_TAKEDOWN_COMPONENTS   = "false"
  DFO_SEARCH_CACHE_LAYERS   = "all"
  DFO_ADMISSION             = "modules"
  DATASETS_PRINCIPAL_SOURCE = "secret"
}

# Cloud Run calls GET /internal/refresh on every API instance each minute, so
# release and catalogue swaps run with CPU allocated. Set this to false before
# rolling back to an image without the route.
apis_refresh_probe = true
