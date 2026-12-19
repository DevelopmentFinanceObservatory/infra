# Pass the platform root's psc_service_attachment_uri and dns_name outputs as
# TF_VAR_platform_psc_service_attachment_uri and TF_VAR_platform_dns_name, as
# for ../apis.
project_id                        = "v2-fin-observatory"
region                            = "northamerica-northeast1"
namespace                         = "dfo-v2"
tier                              = "production"
deployer_service_account          = "dfo-website-deployer@v2-fin-observatory.iam.gserviceaccount.com" # ../deploy-identity output consumer_service_accounts.website
cloudsql_login_role_id            = "dfoV2WebsiteCloudsqlLoginOnly"
platform_postgres_instance_name   = "dfo-v2-platform-postgres"
platform_postgres_connection_name = "v2-fin-observatory:northamerica-northeast1:dfo-v2-platform-postgres"
studio_api_base                   = "https://dfo-v2-ai-950587840944.northamerica-northeast1.run.app"
search_api_base                   = "https://dfo-v2-apis-950587840944.northamerica-northeast1.run.app"
apis_service_name                 = "dfo-v2-apis"
website_url                       = "https://dfo-v2-website-950587840944.northamerica-northeast1.run.app"
datasets_pin_principal_secret_id  = "dfo-v2-datasets-pin-principal"
live_refresh_principal_secret_id  = "dfo-v2-live-refresh-principal"
caller_principal_secret_id        = "dfo-v2-caller-principal"
share_import_principal_secret_id  = "dfo-v2-share-import-principal"
caller_hmac_key_secret_id         = "dfo-v2-caller-hmac-key"

# Empty, so the website sends no event to PostHog.
posthog_key = ""

stateless_deletion_protection = true

# No OAuth client is registered for v2, so the service mounts none and /login
# offers no social sign-in. No SES role or Turnstile widget either, so no email
# sign-in.
sign_in_providers = []

graph_explorer_placeholder_email_domains = ["one.org", "ods.coop", "ode.partners"]
library_enabled                          = false
studio_routing_enabled                   = true
studio_prompt_enabled                    = true
api_key_tag_secrets_version              = "1"
# The `none` placeholder, which admits nobody.
admin_emails_version = "1"

# The website's v2 switches follow the API overlay's mounts
# (../apis/consumers.tfvars: service, datasets, jobs and search, identity 2 and
# keeping). Versions moves downloads onto /v2/datasets and opens the /v2
# gateway, search moves the search page onto POST /v2/search/resolve and needs
# versions, and the Studio seed hands a v2 answer to Studio, which reads it
# through routes 4 and 6. Graph, components, component accounts, share writes,
# share redirects and download citations need the graph or components mount,
# which that overlay leaves off, and visitor tokens need a pinned signing key.
website_v2 = {
  versions_enabled    = true
  search_enabled      = true
  studio_seed_enabled = true
}
