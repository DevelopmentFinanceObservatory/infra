terraform {
  # 1.11 for the write-only arguments in auth_secret.tf and api_key_tag_secrets.tf.
  required_version = ">= 1.11"

  required_providers {
    google = {
      # google_sql_provision_script was introduced in 7.24.0, so that is the honest floor. dcp's 6.23 understates it and holds only through its lock file.
      source  = "hashicorp/google"
      version = ">= 7.24.0"
    }
    random = {
      # 3.7.0 for the ephemeral random_password in auth_secret.tf and api_key_tag_secrets.tf.
      source  = "hashicorp/random"
      version = ">= 3.7.0"
    }
    time = {
      # time_sleep in library_share_check.tf and library_evergreen_alert.tf,
      # which waits out a new log-based metric's propagation to Cloud
      # Monitoring. No specific version feature.
      source  = "hashicorp/time"
      version = ">= 0.9.0"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

locals {
  # Staging names carry the tier, production names none: dfo-dev-website-staging
  # in dfo-dev, dfo-prod-website in dfo-prod. The short form serves ids capped
  # at 30 characters (google_service_account.website_migrator).
  tier_suffix       = { staging = "-staging", production = "" }[var.tier]
  tier_suffix_short = { staging = "-stg", production = "" }[var.tier]

  # Prefix for the service and its secrets and Job.
  website_name = "${var.namespace}-website${local.tier_suffix}"

  v1_route_groups    = toset(["datasets", "graph", "components", "share-writes", "share-slots", "search"])
  v1_route_timestamp = "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$"
  website_v2_env     = { for switch, enabled in var.website_v2 : "V2_${upper(switch)}" => tostring(enabled) }
  website_share_read_env = {
    for name in ["V2_COMPONENTS_ENABLED", "V2_VERSIONS_ENABLED"] : name => local.website_v2_env[name]
  }
  # The website and its Library check share the refresh grant. The API stack
  # owns the secret, and the website service module grants this runtime access.
  website_share_read_secret_env = {
    LIVE_REFRESH_PRINCIPAL = { secret_id = var.live_refresh_principal_secret_id, version = "latest" }
  }
  website_rollout_env = merge(local.website_v2_env, {
    GUEST_ISSUE_DAILY_MAX = tostring(var.guest_issue_daily_max)
    STUDIO_GUEST_PROMPTS  = tostring(var.studio_guest_prompts)
    V1_ROUTE_NOTICES = jsonencode({
      for group, notice in var.v1_route_notices : group => merge(
        { deprecated_at = notice.deprecated_at },
        notice.sunset_at == null ? {} : { sunset_at = notice.sunset_at },
      )
    })
    V1_ROUTE_RETIREMENTS = jsonencode(sort(tolist(var.v1_route_retirements)))
  })
}

resource "google_project_service" "apis" {
  for_each = toset([
    "cloudscheduler.googleapis.com",
    "compute.googleapis.com",
    "dns.googleapis.com",
  ])
  service            = each.key
  disable_on_destroy = false
}

# This stack's private network path to the shared Cloud SQL instance in
# the platform stack. The instance authorises this project on its side. This
# is the other half. See infra/modules/consumer-psc-network/README.md for
# the subnet range assignment and the no-NAT/no-firewall rationale.
module "psc_network" {
  source = "../../modules/consumer-psc-network"

  project_id = var.project_id
  region     = var.region

  network_name = "${var.namespace}-website-psc"
  subnet_cidr  = "10.100.1.0/24"

  service_attachment_uri = var.platform_psc_service_attachment_uri
  dns_name               = var.platform_dns_name

  depends_on = [google_project_service.apis]
}

# The dfo-website CI image-deployer (provisioned in ../foundation) needs
# actAs on the runtime SA it deploys, and run.developer on the service
# itself, to push image-only revision updates. The module below grants both
# from its deployer_members.
data "google_service_account" "website_deployer" {
  account_id = var.deployer_service_account
}

# The ai stack's studio API token secret, read by secret_id so this plan
# never depends on that stack having applied. See README.
data "google_secret_manager_secret" "studio_api_token" {
  secret_id = "${var.namespace}-studio-api-token"
}

# The ai stack's MCP API token secret, read by secret_id like the studio token above. See README.
data "google_secret_manager_secret" "mcp_api_token" {
  secret_id = "${var.namespace}-mcp-api-token"
}

# TypeSafe's API key, created by hand and shared with the apis stack's Jev
# binder (apis/main.tf). Read by secret_id like the studio token above. The
# website's Library checks each published or edited text against the
# evergreen rule with it. Without a working key the service runs, and only a
# Library publish or text edit answers 503 (library_evergreen_alert.tf).
data "google_secret_manager_secret" "typesafe" {
  secret_id = "${var.namespace}-typesafe-api-key"
}

# dfo-website deploys its `staging` branch to this service in dfo-dev and
# its `main` branch in dfo-prod. The service has its own image-deployer SA
# (above), so only a push to that branch can reach it. See README.md for
# the studio and auth settings below.
module "website_service" {
  source = "../../modules/cloud-run-service"

  project_id          = var.project_id
  region              = var.region
  deletion_protection = var.stateless_deletion_protection
  service_name        = local.website_name
  bootstrap_image     = "gcr.io/cloudrun/hello"
  container_port      = 8080

  ingress = var.ingress

  env_vars = merge({
    WEBSITE_DB_HOST                     = var.platform_dns_name
    WEBSITE_DB_NAME                     = google_sql_database.website.name
    WEBSITE_DB_USER                     = google_sql_user.website_runtime.name
    WEBSITE_DB_INSTANCE_CONNECTION_NAME = var.platform_postgres_connection_name

    # This service's own public origin. See var.website_url.
    BETTER_AUTH_URL = var.website_url

    # The ai harness the /api/studio/* proxy forwards to. See var.studio_api_base.
    STUDIO_API_BASE = var.studio_api_base

    # The apis service the search, datasets and graph proxies forward to. See var.search_api_base.
    SEARCH_API_BASE = var.search_api_base

    # PostHog usage telemetry (project key and EU ingest endpoint). The key is a public write-only token by design, shipped in client-side JavaScript on every PostHog site, so it mounts as a plain env var rather than a secret. See README, "PostHog telemetry".
    POSTHOG_KEY  = var.posthog_key
    POSTHOG_HOST = var.posthog_host

    # Which environment this service is, for the environment property on telemetry events. One PostHog project serves every environment, so the events must say which one they came from.
    ENVIRONMENT = var.tier

    # Whether the public sees the Library. See var.library_enabled.
    LIBRARY_ENABLED = tostring(var.library_enabled)

    # Whether Get Data opts in to the search API's Studio router. See var.studio_routing_enabled.
    STUDIO_ROUTING_ENABLED = tostring(var.studio_routing_enabled)

    # Whether Studio pages draw the Prompt layout. See var.studio_prompt_enabled.
    STUDIO_PROMPT_ENABLED = tostring(var.studio_prompt_enabled)

    # The bucket holding the docs corpus versions and the current.json pointer the website polls. See docs_corpus.tf.
    DOCS_BUCKET = google_storage_bucket.docs_corpus.name
    },
    # Set only behind a proxy chain. Omitted when null, so the app keeps its default of 0. See var.trusted_proxy_hops.
    var.trusted_proxy_hops == null ? {} : { TRUSTED_PROXY_HOPS = tostring(var.trusted_proxy_hops) },
    # Email sign-in settings (AUTH_EMAIL_FROM, the SES role, Turnstile site key) come from email_sign_in.tf.
    local.email_sign_in_env_vars,
    local.token_signing_env,
    local.website_rollout_env,
    local.public_apis_env,
  )
  # Sign-in provider pairs (GOOGLE_*, GITHUB_*, MICROSOFT_*) come from sign_in_providers.tf.
  # TURNSTILE_SECRET_KEY comes from email_sign_in.tf.
  secret_env_vars = merge({
    BETTER_AUTH_SECRET = {
      secret_id = google_secret_manager_secret.website_better_auth_secret.secret_id
      # Pinned, not latest, so warm and new instances never disagree on the
      # signing key during a rotation. See README.
      version = google_secret_manager_secret_version.website_better_auth_secret.version
    }
    # Key the /mcp proxy HMACs the client IP with to form the x-dfo-caller header it sends upstream. The apis stack owns and pins the secret and mounts it as DFO_CALLER_HMAC_KEY. This mount reads latest, as for DFO_PRINCIPAL below. See README.
    CALLER_HMAC_KEY = { secret_id = var.caller_hmac_key_secret_id }
    # Bearer token the studio proxy sends to the harness. Not version-pinned.
    # See README.
    STUDIO_TOKEN = { secret_id = data.google_secret_manager_secret.studio_api_token.secret_id }
    # Bearer token the /mcp proxy sends to the harness's MCP mounts, which refuse a request without it. Not version-pinned. See README.
    MCP_API_TOKEN = { secret_id = data.google_secret_manager_secret.mcp_api_token.secret_id }
    # Key for TypeSafe's Jev model, which holds a Library publish or text edit to the evergreen rule. Not version-pinned: the secret is managed by hand and shared with the apis service, which also reads latest. See README.
    TYPESAFE_API_KEY = { secret_id = data.google_secret_manager_secret.typesafe.secret_id }
    # The email domains the Graph Explorer admits. Empty admits nobody. See graph_explorer_domains.tf.
    GRAPH_EXPLORER_EMAIL_DOMAINS = { secret_id = google_secret_manager_secret.website_graph_explorer_email_domains.secret_id }
    # Slack incoming webhook for feedback submissions. Not version-pinned:
    # values are added out-of-band and the newest must win. See README and
    # feedback_webhook.tf.
    FEEDBACK_SLACK_WEBHOOK_URL = { secret_id = google_secret_manager_secret.website_feedback_slack_webhook.secret_id }
    # Bearer value the app sends as x-dfo-principal on its server-side
    # datasets pin call. The apis stack owns and pins the secret; this
    # mount reads latest, since this stack holds no version resource of
    # its own to pin against. See README.
    DFO_PRINCIPAL = { secret_id = var.datasets_pin_principal_secret_id }
    # Value the app sends as x-dfo-caller-principal on every dfo-apis call, so
    # dfo-apis trusts the x-dfo-caller beside it. Unset, neither header is sent.
    # The apis stack owns and pins the secret. This mount reads latest, as for
    # DFO_PRINCIPAL above. See README.
    DFO_CALLER_PRINCIPAL = { secret_id = var.caller_principal_secret_id }
    # Comma-separated emails or bare domains whose signed-in users' events carry internal_eng: true. Not version-pinned: the list is added out-of-band and the newest must win. See internal_eng_emails.tf and README.
    INTERNAL_ENG_EMAILS = { secret_id = google_secret_manager_secret.website_internal_eng_emails.secret_id }
    # Comma-separated emails of the signed-in users who may open /admin/api-keys. Pinned to var.admin_emails_version, so a new list reaches instances only through the revision the apply of a reviewed pin creates. The reviewer reads the version the pin names, since the pin shows no address. See admin_emails.tf and README.
    ADMIN_EMAILS = {
      secret_id = google_secret_manager_secret.website_admin_emails.secret_id
      version   = var.admin_emails_version
    }
    # Comma-separated secrets that sign and verify the tag on every API key. Pinned to var.api_key_tag_secrets_version, so a new version reaches instances only through the revision its apply creates, and a bad version never reaches an instance that starts on autoscale. See api_key_tag_secrets.tf and README.
    API_KEY_TAG_SECRETS = {
      secret_id = google_secret_manager_secret.website_api_key_tag_secrets.secret_id
      version   = var.api_key_tag_secrets_version
    }
    },
    # The export key (event_export.tf), where the export is enabled. The app HMACs the user id with it into the x-dfo-account header it sends the harness, so a Studio account digest equals the exported user hash. Pinned to the Job's version, so a rotation reaches the service and the Job in one apply. The module grants this runtime account accessor on the secret. See README.
    var.event_export_enabled ? {
      EXPORT_ID_HMAC_KEY = {
        secret_id = google_secret_manager_secret.website_export_hmac_key[0].secret_id
        version   = google_secret_manager_secret_version.website_export_hmac_key[0].version
      }
    } : {},
    local.sign_in_secret_env_vars,
    local.email_sign_in_secret_env_vars,
    local.token_signing_secret,
    local.website_share_read_secret_env,
    local.public_apis_secret_env,
  )

  deployer_members = ["serviceAccount:${data.google_service_account.website_deployer.email}"]

  min_instances = var.min_instances
  max_instances = 5
  # Combined cap across old and new revisions during a rollout, so the
  # platform stack's max_connections budget holds at the cap.
  service_max_instances = 5
  cpu                   = "1"
  # Next.js holds about 380 MiB at steady state, so a burst of large docs
  # pages pushed a 512Mi instance past its limit.
  memory = "2Gi"
  # The /api/studio/* proxy streams ai agent runs, which that service allows 900s.
  # Matches the ai service so the proxy is never the hop that cuts a long run off.
  timeout_seconds   = 900
  startup_cpu_boost = true
  cpu_idle          = true
  # Next opens the port before instrumentation's register() resolves, and
  # holds requests until it does. register() waits for the docs corpus to
  # load (up to 8 s), so a request to a static route answers only after the
  # load, and the load runs on startup CPU. The hello bootstrap image answers
  # 200 on every path.
  startup_http_probe = {
    path              = "/robots.txt"
    period_seconds    = 10
    timeout_seconds   = 10
    failure_threshold = 12
  }

  allow_unauthenticated = true # provisional, public until an auth model exists

  vpc_access = {
    network    = module.psc_network.network_id
    subnetwork = module.psc_network.subnetwork_id
  }

  # The first revision that mounts TURNSTILE_SECRET_KEY, INTERNAL_ENG_EMAILS, ADMIN_EMAILS, API_KEY_TAG_SECRETS or GRAPH_EXPLORER_EMAIL_DOMAINS must wait for that secret's first version (email_sign_in.tf, internal_eng_emails.tf, admin_emails.tf, api_key_tag_secrets.tf, graph_explorer_domains.tf), or the mount cannot resolve. See the module README's "Ordering a revision on out-of-module resources" section.
  readiness_dependencies = [
    google_secret_manager_secret_version.website_turnstile_secret_key_placeholder.id,
    google_secret_manager_secret_version.website_internal_eng_emails_placeholder.id,
    google_secret_manager_secret_version.website_admin_emails_placeholder.id,
    google_secret_manager_secret_version.website_api_key_tag_secrets.id,
    google_secret_manager_secret_version.website_graph_explorer_email_domains_placeholder.id,
  ]
}

# The website's server-side proxies call the apis service with an ID token
# minted as this runtime account. The grant lives here, beside the account,
# because the apis stack applies first and so cannot name an account this
# stack creates.
resource "google_cloud_run_v2_service_iam_member" "website_apis_invoker" {
  project  = var.project_id
  location = var.region
  name     = var.apis_service_name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${module.website_service.runtime_service_account_email}"
}

# Every alert policy in the stack notifies this channel
# (library_share_check.tf, library_evergreen_alert.tf). Its absence leaves the
# policies in Cloud Monitoring with no one notified, as in dfo-dev.
data "google_monitoring_notification_channel" "alerts" {
  count = var.alert_notification_channel == null ? 0 : 1

  project      = var.project_id
  display_name = var.alert_notification_channel
}

locals {
  alert_notification_channels = data.google_monitoring_notification_channel.alerts[*].name
}
