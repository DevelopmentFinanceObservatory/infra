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
# (../apis/consumers.tfvars). README.md, "Website v2 switches", says what each
# needs. The visitor token and download citation switches sign with a key, so
# the plan fails until the operator supplies its version as
# TF_VAR_token_signing_key_version.
website_v2 = {
  versions_enabled                  = true
  search_enabled                    = true
  studio_seed_enabled               = true
  graph_enabled                     = true
  components_enabled                = true
  component_accounts_enabled        = true
  component_share_writes_enabled    = true
  component_share_redirects_enabled = true
  download_citations_enabled        = true
  visitor_tokens_enabled            = true
}

# v2 has no sign-in, so every tester is a guest and most share one address.
# These give one address 500 new guests and 500 Studio prompts a UTC day, where
# production gives 50 and 5.
guest_issue_daily_max = 500
studio_guest_prompts  = 500
