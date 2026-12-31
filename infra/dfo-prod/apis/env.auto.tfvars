# Values for this environment that the shared stack code in
# infra/stacks/apis declares with no default. A commented line is a value
# that exists only after another stack applies; plan fails until it is set.
project_id                        = "prod-fin-observatory"
region                            = "europe-west1"
namespace                         = "dfo-prod"
cloudsql_login_role_id            = "dfoProdApisCloudsqlLoginOnly"
datacommons_service_name          = "dfo-prod-dc-datacommons-service"
datasets_working_bucket_name      = "prod-fin-observatory-datasets-working"
datasets_pinned_bucket_name       = "prod-fin-observatory-datasets-pinned"
platform_postgres_instance_name   = "dfo-prod-platform-postgres"
platform_postgres_connection_name = "prod-fin-observatory:europe-west1:dfo-prod-platform-postgres"
datasets_database_name            = "datasets"
presentation_database_name        = "presentation"
datasets_migrator_secret_id       = "projects/prod-fin-observatory/secrets/dfo-prod-datasets-migrator-password"
presentation_migrator_secret_id   = "projects/prod-fin-observatory/secrets/dfo-prod-presentation-migrator-password"
dc_spanner_connection_id          = "dfo_prod_dc_spanner_connection"
dc_spanner_instance_id            = "dfo-prod-dc-instance"
dc_spanner_database_id            = "dfo-prod-dc-db"
datasets_migrator_db_user         = "dfo-prod-datasets-migrator"
presentation_migrator_db_user     = "dfo-prod-presentation-migrator"

search_graph_base                   = "https://dfo-prod-dc-datacommons-service-533754688761.europe-west1.run.app"                                                     # dcp service, deterministic Cloud Run URL
datasets_graph_base_url             = "https://dfo-prod-dc-datacommons-service-533754688761.europe-west1.run.app/core/api"                                            # dcp service plus /core/api
datasets_sdmx_base_url              = "https://dfo-prod-dc-datacommons-service-533754688761.europe-west1.run.app/core/api"                                            # dcp service plus /core/api
graph_dcp_base_url                  = "https://dfo-prod-dc-datacommons-service-533754688761.europe-west1.run.app/core/api"                                            # dcp service plus /core/api
dfo_public_site_url                 = "https://developmentfinance.org"                                                                                                # website stack website_url
platform_psc_service_attachment_uri = "projects/ic74f9d0cb948e2dap-tp/regions/europe-west1/serviceAttachments/a-b588fda303da-psc-service-attachment-18d4894ca2dc23a8" # platform output psc_service_attachment_uri
platform_dns_name                   = "b588fda303da.1b8f7kohjv63q.europe-west1.sql.goog"                                                                              # platform output dns_name

# Terraform refuses to destroy or replace this stack's Cloud Run services and Jobs.
stateless_deletion_protection = true

# One warm datasets worker, so the first download after an idle spell starts
# at once. cpu_idle bills it at the idle rate between operations.
datasets_worker_min_instances = 1

# The run.app URL refuses anonymous callers. A caller reaches it with an ID
# token minted as an identity holding roles/run.invoker on the service, or with
# a person's own token through `gcloud run services proxy` under a project
# role that carries run.routes.invoke. A person without one gets invoker and
# viewer grants through the invokers object of dfo-prod-apis-principals. See
# "Caller authentication" in infra/dfo-dev/apis/README.md.
allow_unauthenticated = false

# One Gemini key per caller, all in AI Studio project gen-lang-client-0530528735.
gemini_api_key_secret_id                  = "dfo-prod-apis-gemini-api-key"
search_catalogue_gemini_api_key_secret_id = "dfo-prod-search-catalogue-gemini-api-key"

# Jev binds every query, with Gemini as its fallback.
# The key is the hand-made dfo-prod-typesafe-api-key secret.
search_binder = "jev"

# Unpauses the graph release builder's Scheduler trigger and enables its
# alert policies. The deployed dfo-apis image carries graph_release.job.
graph_release_enabled = true

# The release job verifies these against the candidate image before traffic moves.
graph_reader_formats = { release = 6, catalogue = 8 }

# The builder has published in prod, so the apis service, the datasets worker,
# the maintenance job and the search catalogue job get GRAPH_RELEASE_URI,
# which dfo-apis needs to start.
graph_release_serving = true

# The apis service, datasets worker and search catalogue job serve the code
# index and coverage from the release.
graph_release_coverage = true

# The origin catalogue is read from the release as well.
graph_release_origin = true

# Prod's Data Commons has not imported IATI, so the builder leaves it out of
# the release. Drop this once prod imports IATI.
graph_release_withhold_datasets = ["IATI"]

# The graph release builder starts the search catalogue job after each
# publish and the deploy after each deploy, so no Scheduler tick or
# heartbeat alert runs.
search_catalogue_tick = false

# The Slack channel #one-data-platform-alerts, a Cloud Monitoring channel made
# by hand in the console (infra/dfo-prod/apis/README.md "Alerts"). Plan fails
# until it exists.
# Every apis alert policy notifies it.
alert_notification_channel = "one-data-platform-alerts"

# Sets the Jev call semaphore size per apis process to 32. The image runs one
# uvicorn worker per instance, so the ceiling is 32 x 1 x 5 instances = 160 in
# flight. Leaving it unset keeps the apis code
# default.
search_jev_max_concurrency = 32

# The publish and recipe routes refuse a version 1 recipe the rewrite cannot
# bring to version 2, and the analysis route refuses a derived root whose
# recipe is not at version 2 (dfo-apis deploy/README.md, "Recipe migration to
# schema version 2").
datasets_recipe_write_fence                 = true
datasets_analysis_refuse_unmigrated_recipes = true

# The reference gate's accepted exceptions, a pinned-bucket object at one
# generation.
datasets_reference_gate_accepts_uri = "gs://prod-fin-observatory-datasets-pinned/reference-gate/accepts-20261204T130834Z.txt#1796389717747232"

# The API service's bare Cloud Run origin (../ai dfo_apis_url, ../website
# search_api_base), the audience callers mint their Google ID token for.
datasets_service_token_audience = "https://dfo-prod-apis-533754688761.europe-west1.run.app"

# The website's origin (../website website_url). Its pages post to /v2 through
# its gateway, which forwards the browser's Origin, and the API refuses a /v2
# POST from an Origin this list lacks. The same list is the CORS allow-list the
# API answers every mounted surface with.
dfo_cors_origins = "https://developmentfinance.org"

# The owner's five values. The plan fails while one is unset (README.md,
# "Operator inputs"): the published version of dfo-prod-token-verify-keys, the
# digest-pinned dfo-apis image with the takedown commands, the people or groups
# who run takedowns, the published version of
# dfo-prod-cloudflare-datasets-purge, and the zone ID.
token_verify_keys_version         = null
datasets_takedown_image           = null
datasets_takedown_operators       = []
datasets_edge_purge_token_version = null
datasets_edge_purge_zone_id       = null

# The search query parser (parser_service.tf). With model alone it declares the
# image's repository. An edit of its own adds the image, and with it the
# service (README.md, "Search query parser").
parser_service = {
  model = "exp9-D-all-Q8_0+exp9-D-all-65k-Q8_0"
}

# Two concurrent analysis renders need more than 4 GiB, and Cloud Run allows
# at most 4 GiB of memory on one vCPU.
apis_cpu    = "2"
apis_memory = "8Gi"

# Cloud Run calls GET /internal/refresh on every API instance each minute, so
# release and catalogue swaps run with CPU allocated. Set this to false before
# rolling back to an image without the route.
apis_refresh_probe = true
