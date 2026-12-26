project_id                               = "v2-fin-observatory"
region                                   = "northamerica-northeast1"
namespace                                = "dfo-v2"
cloudsql_login_role_id                   = "dfoV2AiCloudsqlLoginOnly"
gemini_api_key_secret_id                 = "dfo-v2-ai-gemini-api-key"
dfo_apis_url                             = "https://dfo-v2-apis-950587840944.northamerica-northeast1.run.app"
apis_service_name                        = "dfo-v2-apis"
datasets_first_party_principal_secret_id = "dfo-v2-datasets-first-party-principal"
live_refresh_principal_secret_id         = "dfo-v2-live-refresh-principal"
caller_principal_secret_id               = "dfo-v2-caller-principal"
# A chart view's iframe loads the presentation files from the MCP host's
# browser, which sends no bearer, so they come from this public service's own
# open /mcp/presentation mount, not the private website.
presentation_public_url = "https://dfo-v2-ai-950587840944.northamerica-northeast1.run.app/mcp/presentation"
# The private v2 website (../website), deterministic Cloud Run URL.
site_origin                       = "https://dfo-v2-website-950587840944.northamerica-northeast1.run.app"
platform_postgres_instance_name   = "dfo-v2-platform-postgres"
platform_postgres_connection_name = "v2-fin-observatory:northamerica-northeast1:dfo-v2-platform-postgres"
stateless_deletion_protection     = true

# No Langfuse project serves v2, so the service mounts no Langfuse key and the
# export Job stays off.
langfuse_tracing_enabled = false

# The service mounts dev's Jev key, which is read where it is.
jev_secret = {
  project   = "dev-fin-observatory"
  secret_id = "dfo-dev-ai-typesafe-api-key"
}

# Dev's settings, so the gate runs the harness as dev does.
external_mint_concurrency = 3
studio_tool_transport     = "in_process"

# The harness's v2 switches follow the mounts of ../apis/consumers.tfvars. Its
# startup reads the Presentation catalogue from the API, so apply this root
# after that overlay.
harness_v2 = {
  graph_enabled        = true
  presentation_enabled = true
  components_enabled   = true
}

# v2 holds no hand-made plan rewrite Job, so harness_maintenance_jobs.tf creates
# all four Jobs and imports nothing.
adopt_hand_made_plan_rewrite_job = false

# harness_maintenance_job_image stays null: the Jobs are created on the image
# the service reports, gcr.io/cloudrun/hello on the first apply, because no
# image exists in this root's dfo-ai repository until the first deploy. An
# operator points a Job at a dfo-ai image before executing it. See README.md,
# "Harness maintenance Jobs".
