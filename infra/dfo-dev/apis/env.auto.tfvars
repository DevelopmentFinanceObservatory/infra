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

stateless_deletion_protection = false

# Each caller sends an ID token minted as an identity with run.invoker.
# Developers without a project role that includes run.routes.invoke get invoker
# and viewer grants through the invokers object of dfo-dev-apis-principals. See
# "Caller authentication" in infra/dfo-dev/apis/README.md.
allow_unauthenticated = false

graph_release_enabled = true

# The release job verifies these against the candidate image before traffic
# moves.
graph_reader_formats = { release = 6, catalogue = 8 }

graph_release_serving = true

graph_release_coverage = true

graph_release_origin = true

# Gemini is the fallback. The key is the hand-made dfo-dev-typesafe-api-key
# secret.
search_binder = "jev"

# The graph release builder starts the search catalogue job after each publish,
# and the deploy after each deploy, so no tick or heartbeat alert is needed.
search_catalogue_tick = false

gemini_api_key_secret_id                  = "dfo-dev-apis-gemini-api-key"
search_catalogue_gemini_api_key_secret_id = "dfo-dev-search-catalogue-gemini-api-key"
# Revisions from before the key split still mount this shared key, so both
# identities keep access until the rollback window passes.
gemini_api_key_retained_secret_ids = ["dfo-dev-gemini-api-key"]

# The publish and recipe routes refuse a version 1 recipe that the rewrite
# cannot bring to version 2, and the analysis route refuses with
# recipe_not_migrated a derived root whose recipe is not stored in format 2.
datasets_recipe_write_fence                 = true
datasets_analysis_refuse_unmigrated_recipes = true

# The reference gate's accepted exceptions, pinned to one object generation.
datasets_reference_gate_accepts_uri = "gs://dev-fin-observatory-datasets-pinned/reference-gate/accepts-20261202T074303Z.txt#1796197553736488"

# Built from DevelopmentFinanceObservatory/search-parser's
# deploy/serve/Dockerfile. `model` is the id that the image's /health reports. A
# new image follows README "Search query parser" steps 2 to 4.
parser_service = {
  image = "northamerica-northeast1-docker.pkg.dev/dev-fin-observatory/search-parser/parser-serve@sha256:9aad2a5ef92e7d369d226137f1835836d592c234c8c0bb8f61425a2d1f5f37a0"
  model = "exp9-D-all-Q8_0+exp9-D-all-65k-Q8_0"
}

# The v2 settings of v2-on.tfvars. docs/switch-to-v2.md gives the order in which
# the last of them come on.
v2_settings = {
  DFO_V2_MOUNT_SERVICE      = "true"
  DFO_V2_MOUNT_DATASETS     = "true"
  DFO_V2_MOUNT_JOBS         = "true"
  DFO_V2_MOUNT_SEARCH       = "true"
  DFO_V2_MOUNT_GRAPH        = "true"
  DFO_V2_MOUNT_COMPONENTS   = "true"
  DFO_V2_COMPONENT_WRITES   = "true"
  DFO_V2_IDENTITY           = "false"
  DFO_V2_KEEPING            = "true"
  DFO_V2_DEFINITION_ROWS    = "false"
  DFO_V2_ANSWER_MEMO        = "false"
  DFO_V2_LIVE_SLOT_PASS     = "false"
  DFO_V2_ANSWER_SHARES      = "true"
  DFO_V2_DAILY_LIMIT_SCALE  = "1"
  DFO_EMIT_V2_PATHS         = "false"
  DFO_TAKEDOWN_COMPONENTS   = "true"
  DFO_SEARCH_CACHE_LAYERS   = "reduced"
  DFO_ADMISSION             = "classes"
  DATASETS_PRINCIPAL_SOURCE = "account"
}

# Cloud Run calls GET /internal/refresh on every API instance each minute, so
# that release and catalogue swaps run with CPU allocated. Set this to false
# before rolling back to an image without the route.
apis_refresh_probe = true

# The audience callers mint their Google ID token for. The API logs what each
# service account would be allowed while DATASETS_PRINCIPAL_SOURCE is "secret".
datasets_service_token_audience = "https://dfo-dev-apis-zms5lj4zhq-nn.a.run.app"

datasets_recover_schedule_enabled              = true
datasets_reconcile_slot_holds_schedule_enabled = true

# The website's origin (../website website_url). The API refuses a /v2 POST from
# an Origin this list lacks.
dfo_cors_origins = "https://dfo-dev-website-staging-zms5lj4zhq-nn.a.run.app"

# The published version of dfo-dev-token-verify-keys, the public ES256 JWKS.
token_verify_keys_version = "1"

# The API image that a takedown runs.
datasets_takedown_image = "northamerica-northeast1-docker.pkg.dev/dev-fin-observatory/STAND-IN/apis@sha256:0000000000000000000000000000000000000000000000000000000000000000"

# Lets the maintenance Job read the files that the assistant's conversations
# cite, while version 1's data is brought across.
datasets_backfill_reads_ai_frames = true
