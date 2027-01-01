terraform {
  # 1.11 for the write-only arguments in auth_secret.tf and api_key_tag_secrets.tf.
  required_version = ">= 1.11"

  required_providers {
    google = {
      # google_sql_provision_script was introduced in 7.24.0. dcp's 6.23
      # understates it and works only through its lock file.
      source  = "hashicorp/google"
      version = ">= 7.24.0"
    }
    random = {
      # 3.7.0 for the ephemeral random_password in auth_secret.tf and api_key_tag_secrets.tf.
      source  = "hashicorp/random"
      version = ">= 3.7.0"
    }
    time = {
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
  tier_suffix       = { staging = "-staging", production = "" }[var.tier]
  tier_suffix_short = { staging = "-stg", production = "" }[var.tier]

  website_name = "${var.namespace}-website${local.tier_suffix}"

  v1_route_groups    = toset(["datasets", "graph", "components", "share-writes", "share-slots", "search"])
  v1_route_timestamp = "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$"
  website_v2_env     = { for switch, enabled in var.website_v2 : "V2_${upper(switch)}" => tostring(enabled) }
  website_share_read_env = {
    for name in ["V2_COMPONENTS_ENABLED", "V2_VERSIONS_ENABLED"] : name => local.website_v2_env[name]
  }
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

# See infra/modules/consumer-psc-network/README.md for the subnet range
# assignment and the no-NAT/no-firewall rationale.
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

data "google_service_account" "website_deployer" {
  account_id = var.deployer_service_account
}

# Read by secret_id, so this plan never depends on the ai stack having applied.
# See README.
data "google_secret_manager_secret" "studio_api_token" {
  secret_id = "${var.namespace}-studio-api-token"
}

data "google_secret_manager_secret" "mcp_api_token" {
  secret_id = "${var.namespace}-mcp-api-token"
}

# TypeSafe's API key, created by hand and shared with the apis stack. Without a
# working key the service runs, and only a Library publish or text edit answers
# 503 (library_evergreen_alert.tf).
data "google_secret_manager_secret" "typesafe" {
  secret_id = "${var.namespace}-typesafe-api-key"
}

# dfo-website deploys its `dev` branch to this service in dfo-dev and its
# `main` branch in dfo-prod.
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

    BETTER_AUTH_URL = var.website_url

    STUDIO_API_BASE = var.studio_api_base

    SEARCH_API_BASE = var.search_api_base

    # The key is a public write-only token by design, shipped in client-side
    # JavaScript, so it mounts as a plain env var. See README, "PostHog
    # telemetry".
    POSTHOG_KEY  = var.posthog_key
    POSTHOG_HOST = var.posthog_host

    # One PostHog project serves every environment.
    ENVIRONMENT = var.tier

    LIBRARY_ENABLED = tostring(var.library_enabled)

    STUDIO_ROUTING_ENABLED = tostring(var.studio_routing_enabled)

    STUDIO_PROMPT_ENABLED = tostring(var.studio_prompt_enabled)

    DOCS_BUCKET = google_storage_bucket.docs_corpus.name
    },
    # Set only behind a proxy chain. Omitted when null, so the app keeps its
    # default of 0.
    var.trusted_proxy_hops == null ? {} : { TRUSTED_PROXY_HOPS = tostring(var.trusted_proxy_hops) },
    local.email_sign_in_env_vars,
    local.token_signing_env,
    local.website_rollout_env,
  )
  secret_env_vars = merge({
    BETTER_AUTH_SECRET = {
      secret_id = google_secret_manager_secret.website_better_auth_secret.secret_id
      # Pinned, so warm and new instances never disagree on the signing key
      # during a rotation. See README.
      version = google_secret_manager_secret_version.website_better_auth_secret.version
    }
    # The apis stack owns and pins the secret and mounts it as
    # DFO_CALLER_HMAC_KEY. This mount reads latest, as for DFO_PRINCIPAL below.
    CALLER_HMAC_KEY = { secret_id = var.caller_hmac_key_secret_id }
    STUDIO_TOKEN    = { secret_id = data.google_secret_manager_secret.studio_api_token.secret_id }
    # The harness's MCP mounts refuse a request without it.
    MCP_API_TOKEN = { secret_id = data.google_secret_manager_secret.mcp_api_token.secret_id }
    # Not version-pinned: the secret is managed by hand and shared with the apis
    # service, which also reads latest.
    TYPESAFE_API_KEY = { secret_id = data.google_secret_manager_secret.typesafe.secret_id }
    # Empty admits nobody.
    GRAPH_EXPLORER_EMAIL_DOMAINS = { secret_id = google_secret_manager_secret.website_graph_explorer_email_domains.secret_id }
    # Not version-pinned: values are added by hand and the newest must win.
    FEEDBACK_SLACK_WEBHOOK_URL = { secret_id = google_secret_manager_secret.website_feedback_slack_webhook.secret_id }
    # The apis stack owns and pins the secret. This mount reads latest, since
    # this stack has no version resource to pin against. See README.
    DFO_PRINCIPAL = { secret_id = var.datasets_pin_principal_secret_id }
    # Makes dfo-apis trust the x-dfo-caller beside it. Unset, neither header is
    # sent. Reads latest, as for DFO_PRINCIPAL above.
    DFO_CALLER_PRINCIPAL = { secret_id = var.caller_principal_secret_id }
    # Not version-pinned: the list is added by hand and the newest must win.
    INTERNAL_ENG_EMAILS = { secret_id = google_secret_manager_secret.website_internal_eng_emails.secret_id }
    # Pinned, so a new list reaches instances only through a reviewed pin. The
    # pin shows no address, so the reviewer reads the version it names. See
    # admin_emails.tf.
    ADMIN_EMAILS = {
      secret_id = google_secret_manager_secret.website_admin_emails.secret_id
      version   = var.admin_emails_version
    }
    # Pinned, so a new version reaches instances only through the revision its
    # apply creates, and a bad version never reaches an instance that starts on
    # autoscale.
    API_KEY_TAG_SECRETS = {
      secret_id = google_secret_manager_secret.website_api_key_tag_secrets.secret_id
      version   = var.api_key_tag_secrets_version
    }
    },
    # The app HMACs the user id with the export key into x-dfo-account, so a
    # Studio account digest equals the exported user hash. Pinned to the Job's
    # version, so a rotation reaches the service and the Job in one apply. See
    # README.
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
  )

  deployer_members = ["serviceAccount:${data.google_service_account.website_deployer.email}"]

  min_instances = var.min_instances
  max_instances = 5
  # Combined cap across the revisions that receive traffic, the number the
  # platform stack's max_connections budget counts.
  service_max_instances = 5
  cpu                   = "1"
  # A burst of large docs pages pushes a 512Mi instance past its limit.
  memory = "2Gi"
  # Matches the ai service, so the /api/studio/* proxy is never the hop that
  # cuts a long agent run off.
  timeout_seconds   = 900
  startup_cpu_boost = true
  cpu_idle          = true
  # Next holds requests until instrumentation's register() resolves, which waits
  # for the docs corpus to load (up to 8 s), so a static route answers only
  # after the load. The hello bootstrap image answers 200 on every path.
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

  # The first revision that mounts one of these secrets must wait for that
  # secret's first version, or the mount cannot resolve. See the module README's
  # "Ordering a revision on out-of-module resources" section.
  readiness_dependencies = [
    google_secret_manager_secret_version.website_turnstile_secret_key_placeholder.id,
    google_secret_manager_secret_version.website_internal_eng_emails_placeholder.id,
    google_secret_manager_secret_version.website_admin_emails_placeholder.id,
    google_secret_manager_secret_version.website_api_key_tag_secrets.id,
    google_secret_manager_secret_version.website_graph_explorer_email_domains_placeholder.id,
  ]
}

# The grant lives here because the apis stack applies first and so cannot name
# an account this stack creates.
resource "google_cloud_run_v2_service_iam_member" "website_apis_invoker" {
  project  = var.project_id
  location = var.region
  name     = var.apis_service_name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${module.website_service.runtime_service_account_email}"
}

# Every alert policy in the stack notifies this channel. Without it the policies
# notify no one, as in dfo-dev.
data "google_monitoring_notification_channel" "alerts" {
  count = var.alert_notification_channel == null ? 0 : 1

  project      = var.project_id
  display_name = var.alert_notification_channel
}

locals {
  alert_notification_channels = data.google_monitoring_notification_channel.alerts[*].name
}
