project_id                        = "v2-fin-observatory"
region                            = "northamerica-northeast1"
namespace                         = "dfo-v2"
cloudsql_login_role_id            = "dfoV2ApisCloudsqlLoginOnly"
datacommons_service_name          = "dfo-v2-dc-datacommons-service"
datasets_working_bucket_name      = "v2-fin-observatory-datasets-working"
datasets_pinned_bucket_name       = "v2-fin-observatory-datasets-pinned"
platform_postgres_instance_name   = "dfo-v2-platform-postgres"
platform_postgres_connection_name = "v2-fin-observatory:northamerica-northeast1:dfo-v2-platform-postgres"
datasets_database_name            = "datasets"
presentation_database_name        = "presentation"
datasets_migrator_secret_id       = "projects/v2-fin-observatory/secrets/dfo-v2-datasets-migrator-password"
presentation_migrator_secret_id   = "projects/v2-fin-observatory/secrets/dfo-v2-presentation-migrator-password"
dc_spanner_connection_id          = "dfo_v2_dc_spanner_connection"
dc_spanner_instance_id            = "dfo-v2-dc-instance"
dc_spanner_database_id            = "dfo-v2-dc-db"
datasets_migrator_db_user         = "dfo-v2-datasets-migrator"
presentation_migrator_db_user     = "dfo-v2-presentation-migrator"

search_graph_base       = "https://dfo-v2-dc-datacommons-service-950587840944.northamerica-northeast1.run.app"
datasets_graph_base_url = "https://dfo-v2-dc-datacommons-service-950587840944.northamerica-northeast1.run.app/core/api"
datasets_sdmx_base_url  = "https://dfo-v2-dc-datacommons-service-950587840944.northamerica-northeast1.run.app/core/api"
graph_dcp_base_url      = "https://dfo-v2-dc-datacommons-service-950587840944.northamerica-northeast1.run.app/core/api"
# Used to render links. consumers.tfvars names the v2 website instead.
dfo_public_site_url                       = "https://v2.invalid"
stateless_deletion_protection             = true
datasets_worker_min_instances             = 1
allow_unauthenticated                     = false
gemini_api_key_secret_id                  = "dfo-v2-apis-gemini-api-key"
search_catalogue_gemini_api_key_secret_id = "dfo-v2-apis-gemini-api-key"
search_binder                             = "jev"
search_jev_max_concurrency                = 32
search_measurement                        = true

# Placeholder containers ignore these flags. The deploy workflow verifies
# both publications before it starts a real API or worker image.
graph_release_serving                       = true
graph_release_coverage                      = true
graph_release_origin                        = true
graph_reader_formats                        = { release = 6, catalogue = 8 }
graph_release_withhold_datasets             = ["IATI"]
datasets_recipe_write_fence                 = true
datasets_analysis_refuse_unmigrated_recipes = true

# Cloud Run calls GET /internal/refresh on every API instance each minute, so
# release and catalogue swaps run with CPU allocated. Set this to false before
# rolling back to an image without the route.
apis_refresh_probe = true

# The API's own Cloud Run origin (../ai dfo_apis_url, ../website
# search_api_base), the audience both callers mint their Google ID token for.
datasets_service_token_audience = "https://dfo-v2-apis-950587840944.northamerica-northeast1.run.app"

# The runtime accounts the ../ai and ../website roots create. They alone hold
# the publish, pin, refresh and component account grants.
isolated_service_accounts = {
  website = "dfo-v2-website-run@v2-fin-observatory.iam.gserviceaccount.com"
  ai      = "dfo-v2-ai-run@v2-fin-observatory.iam.gserviceaccount.com"
}

# The operator supplies three more values as TF_VARs on every plan, and the
# plan fails without them: token_verify_keys_version, datasets_takedown_image
# and datasets_takedown_operators (README.md, "Values the operator supplies").

# The search query parser service (parser_service.tf): dev's exp9 image, copied
# by digest into this project's repository. README "Search query parser" gives
# the bring-up order.
parser_service = {
  image = "northamerica-northeast1-docker.pkg.dev/v2-fin-observatory/search-parser/parser-serve@sha256:9aad2a5ef92e7d369d226137f1835836d592c234c8c0bb8f61425a2d1f5f37a0"
  model = "exp9-D-all-Q8_0+exp9-D-all-65k-Q8_0"
}
