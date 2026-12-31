# Values for this environment that the shared stack code in
# infra/stacks/website declares with no default.
project_id                          = "dev-fin-observatory"
region                              = "northamerica-northeast1"
namespace                           = "dfo-dev"
tier                                = "staging"
deployer_service_account            = "dfo-website-staging-deployer@dev-fin-observatory.iam.gserviceaccount.com"
cloudsql_login_role_id              = "dfoDevWebsiteCloudsqlLoginOnly"
platform_psc_service_attachment_uri = "projects/fd56baf1868cc60d9p-tp/regions/northamerica-northeast1/serviceAttachments/a-bbd723248b19-psc-service-attachment-e2be3e641f3b4eba"
platform_dns_name                   = "bbd723248b19.3niso0mm9bket.northamerica-northeast1.sql.goog"
platform_postgres_instance_name     = "dfo-dev-platform-postgres"
platform_postgres_connection_name   = "dev-fin-observatory:northamerica-northeast1:dfo-dev-platform-postgres"
studio_api_base                     = "https://dfo-dev-ai-zms5lj4zhq-nn.a.run.app"
search_api_base                     = "https://dfo-dev-apis-zms5lj4zhq-nn.a.run.app"
apis_service_name                   = "dfo-dev-apis" # apis output service_name
website_url                         = "https://dfo-dev-website-staging-zms5lj4zhq-nn.a.run.app"
caller_principal_secret_id          = "dfo-dev-caller-principal"
share_import_principal_secret_id    = "dfo-dev-share-import-principal"
caller_hmac_key_secret_id           = "dfo-dev-caller-hmac-key"
posthog_key                         = "phc_nNtsVfPvZAKPJ5JagTFzvGsndUddT3PNXguGQsMCnSAt"

# Off so destroys and replaces stay unblocked.
stateless_deletion_protection = false

# The role in ONE's SES account that sends sign-in email. It trusts only
# dfo-dev-website-staging-run, and only with this token audience. Staging
# sends real mail from studio@developmentfinance.org, so use test recipients.
ses = {
  role_arn       = "arn:aws:iam::961128127831:role/development-finance-observatory-ses-sender-staging"
  region         = "us-east-1"
  token_audience = "development-finance-observatory-staging"
}

# Cloudflare Turnstile widget "DFO website staging" in the ONE Campaign
# account, for this service's run.app host. Public: the login page renders it.
turnstile_site_key = "0x4AAAAAAFiLWYsFJwHodJgu"

# Organisations the Graph Explorer secret admits until its full list is added.
graph_explorer_placeholder_email_domains = ["one.org", "ods.coop", "ode.partners"]

# Whether the public sees the Library. Admins can publish to it while it is off.
library_enabled = false

# Whether Get Data moves questions that need analysis into Studio. True only while this environment's search API serves studio_routing.
studio_routing_enabled = true

# Whether Studio pages draw the Prompt layout, with /studio?studio=classic as the opt-out. True only while this environment's Studio harness serves the Prompt layout's fields.
studio_prompt_enabled = true

# Version of dfo-dev-website-staging-api-key-tag-secrets that the service mounts. A rotation sets this to each new version in turn. See README, "API key tag secrets".
api_key_tag_secrets_version = "1"

# Version of dfo-dev-website-staging-admin-emails that the service mounts. Each change to the admin list sets this to the new version. See README, "Admin emails".
admin_emails_version = "2"

# dfo-prod's docs publisher, which reads the docs corpus bucket to promote a
# staging corpus version into production (docs_corpus.tf). It is the dfo-prod
# website stack's docs_publisher_service_account output. IAM refuses a binding
# for an account that does not exist, so a dfo-dev apply fails until that
# stack has created it.
docs_corpus_promoter_service_account = "dfo-prod-docs-publisher@prod-fin-observatory.iam.gserviceaccount.com"

# The numeric version of dfo-dev-token-signing-key that holds the private JWK, which
# the operator publishes. The plan fails while it is unset (README.md, "Visitor
# token signing").
token_signing_key_version = null
