# Values for this environment that the shared stack code in
# infra/stacks/ai declares with no default.
project_id                               = "dev-fin-observatory"
region                                   = "northamerica-northeast1"
namespace                                = "dfo-dev"
cloudsql_login_role_id                   = "dfoDevAiCloudsqlLoginOnly"
gemini_api_key_secret_id                 = "dfo-dev-ai-gemini-api-key" # one Gemini key per caller
dfo_apis_url                             = "https://dfo-dev-apis-zms5lj4zhq-nn.a.run.app"
apis_service_name                        = "dfo-dev-apis" # apis output service_name
datasets_first_party_principal_secret_id = "dfo-dev-datasets-first-party-principal"
live_refresh_principal_secret_id         = "dfo-dev-live-refresh-principal"
caller_principal_secret_id               = "dfo-dev-caller-principal"
presentation_public_url                  = "https://dfo-dev-website-staging-zms5lj4zhq-nn.a.run.app/mcp/presentation"
site_origin                              = "https://dfo-dev-website-staging-zms5lj4zhq-nn.a.run.app" # website stack website_url
platform_postgres_instance_name          = "dfo-dev-platform-postgres"
platform_postgres_connection_name        = "dev-fin-observatory:northamerica-northeast1:dfo-dev-platform-postgres"
platform_psc_service_attachment_uri      = "projects/fd56baf1868cc60d9p-tp/regions/northamerica-northeast1/serviceAttachments/a-bbd723248b19-psc-service-attachment-e2be3e641f3b4eba"
platform_dns_name                        = "bbd723248b19.3niso0mm9bket.northamerica-northeast1.sql.goog"

# Off so destroys and replaces stay unblocked.
stateless_deletion_protection = false

# Outside callers hold three fresh get_data builds per harness process, six across the two
# instances. dfo-apis admits two outside builds per instance and refuses the rest with a
# retryable 503, so its ledger, not this cap, bounds outside builds.
external_mint_concurrency = 3

# Studio calls data-mcp and analysis-mcp inside the harness process.
studio_tool_transport = "in_process"

# The shared key the service mounted before. Revisions from then still mount
# it, so the runtime SA keeps access until the rollback window passes.
gemini_api_key_retained_secret_ids = ["dfo-dev-gemini-api-key"]

# The hand-made plan rewrite Job is imported into harness_maintenance_jobs.tf.
adopt_hand_made_plan_rewrite_job = true
