terraform {
  # 1.11 for the write-only arguments in studio_token.tf.
  required_version = ">= 1.11"

  required_providers {
    google = {
      # 7.24.0 for google_sql_provision_script in session_store.tf.
      source  = "hashicorp/google"
      version = ">= 7.24.0"
    }
    random = {
      # 3.7.0 for the ephemeral random_password in studio_token.tf.
      source  = "hashicorp/random"
      version = ">= 3.7.0"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

# Read from a hand-made secret, which scripts/bootstrap-principals.sh writes.
module "principals" {
  source = "../../modules/principals-secret"

  project_id = var.project_id
  namespace  = var.namespace
  stack      = "ai"
}

locals {
  principals = module.principals.principals
}

# Created outside Terraform, as are the Langfuse and TypeSafe secrets below.
data "google_secret_manager_secret" "gemini" {
  secret_id = var.gemini_api_key_secret_id
}

# With `langfuse_tracing_enabled` false the harness exports no traces.
data "google_secret_manager_secret" "langfuse_public_key" {
  count     = var.langfuse_tracing_enabled ? 1 : 0
  secret_id = "${var.namespace}-langfuse-public-key"
}

data "google_secret_manager_secret" "langfuse_secret_key" {
  count     = var.langfuse_tracing_enabled ? 1 : 0
  secret_id = "${var.namespace}-langfuse-secret-key"
}

# For the harness's Jev calls. `jev_secret` names a secret of another project in
# its place. With `jev_key_enabled` false the service mounts no key.
data "google_secret_manager_secret" "typesafe" {
  count     = var.jev_key_enabled ? 1 : 0
  project   = try(var.jev_secret.project, null)
  secret_id = try(var.jev_secret.secret_id, "${var.namespace}-ai-typesafe-api-key")
}

locals {
  # Langfuse Cloud EU, the region the Langfuse keys above belong to.
  langfuse_base_url = "https://cloud.langfuse.com"
  # Sets deployed traces apart from a local harness's, which export under
  # Langfuse's default environment. langfuse_export.tf reads this environment
  # back.
  langfuse_tracing_environment = "${var.namespace}-ai"
}

data "google_service_account" "ai_deployer" {
  account_id = "dfo-ai-deployer@${var.project_id}.iam.gserviceaccount.com"
}

module "ai_service" {
  source = "../../modules/cloud-run-service"

  project_id          = var.project_id
  region              = var.region
  deletion_protection = var.stateless_deletion_protection
  service_name        = "${var.namespace}-ai"
  bootstrap_image     = "gcr.io/cloudrun/hello"
  container_port      = 8080
  retained_secret_ids = var.gemini_api_key_retained_secret_ids

  secret_env_vars = merge({
    GOOGLE_API_KEY = { secret_id = data.google_secret_manager_secret.gemini.secret_id }
    # Not pinned, since the `apis` stack owns the version. A rotation there
    # reaches this service only on this stack's next apply and rollout (README,
    # "Datasets first-party principal").
    DATASETS_FIRST_PARTY_PRINCIPAL = { secret_id = var.datasets_first_party_principal_secret_id }
    # What `POST /api/studio/refresh` compares a request's bearer token with.
    # Owned by the `apis` stack and read at latest, as above (README,
    # "Live-refresh principal").
    LIVE_REFRESH_PRINCIPAL = { secret_id = var.live_refresh_principal_secret_id }
    # analysis-mcp and presentation-mcp send it beside the x-dfo-caller of an
    # external `/mcp` client, so that dfo-apis counts that client's allowance.
    # Owned by the `apis` stack and read at latest, as above (README, "Caller
    # principal").
    DFO_CALLER_PRINCIPAL = { secret_id = var.caller_principal_secret_id }
    STUDIO_API_TOKEN = {
      secret_id = google_secret_manager_secret.studio_api_token.secret_id
      # Pinned, so that warm and new instances cannot disagree during a
      # rotation. The pin moves with the version resource and rolls the service
      # in the same apply.
      version = google_secret_manager_secret_version.studio_api_token.version
    }
    MCP_API_TOKEN = {
      secret_id = google_secret_manager_secret.mcp_api_token.secret_id
      # Pinned, as `STUDIO_API_TOKEN` is.
      version = google_secret_manager_secret_version.mcp_api_token.version
    }
    },
    # Read at `latest` (README, "Langfuse tracing").
    var.langfuse_tracing_enabled ? {
      LANGFUSE_PUBLIC_KEY = { secret_id = data.google_secret_manager_secret.langfuse_public_key[0].secret_id }
      LANGFUSE_SECRET_KEY = { secret_id = data.google_secret_manager_secret.langfuse_secret_key[0].secret_id }
    } : {},
    # Read at `latest` (README, "Jev key").
    var.jev_key_enabled ? {
      # Cloud Run takes a secret of another project by its full name.
      DFO_JEV_API_KEY = {
        secret_id = var.jev_secret == null ? data.google_secret_manager_secret.typesafe[0].secret_id : "projects/${var.jev_secret.project}/secrets/${var.jev_secret.secret_id}"
      }
    } : {},
  )

  env_vars = merge({
    DFO_APIS_URL            = var.dfo_apis_url
    DEFINITION_STORE_BUCKET = google_storage_bucket.definition_store.name
    FRAME_STORE_BUCKET      = google_storage_bucket.materialisation_store.name
    PRESENTATION_PUBLIC_URL = var.presentation_public_url
    DFO_SITE_ORIGIN         = var.site_origin
    # The combined MCP server's ceiling on tool calls: one bucket per instance,
    # shared by every outside caller (`harness.combined_mcp`).
    COMBINED_MCP_REQUESTS_PER_S = "20"
    COMBINED_MCP_BURST          = "60"

    # "orchestrator" is one agent that calls tools itself, "graph" the workflow
    # graph. Unset means "graph".
    STUDIO_ENGINE = "orchestrator"

    # The harness connects through the Cloud SQL connector, which authenticates
    # this identity over IAM, so there is no password to mount.
    SESSION_STORE_INSTANCE_CONNECTION_NAME = var.platform_postgres_connection_name
    SESSION_STORE_DATABASE                 = google_sql_database.ai_sessions.name
    SESSION_STORE_RUNTIME_DB_USER          = google_sql_user.ai_sessions_runtime.name
    },
    # Unset leaves data-mcp's default of 1.
    var.external_mint_concurrency != null ? { EXTERNAL_MINT_CONCURRENCY = tostring(var.external_mint_concurrency) } : {},
    # Unset leaves loopback HTTP on the in-container mounts.
    var.studio_tool_transport != null ? { STUDIO_TOOL_TRANSPORT = var.studio_tool_transport } : {},
    # The harness reads an unset switch as off.
    { for switch, enabled in var.harness_v2 : "V2_${upper(switch)}" => "true" if enabled },
    var.langfuse_tracing_enabled ? {
      LANGFUSE_BASE_URL            = local.langfuse_base_url
      LANGFUSE_TRACING_ENVIRONMENT = local.langfuse_tracing_environment
    } : {},
  )

  deployer_members = ["serviceAccount:${data.google_service_account.ai_deployer.email}"]

  # One warm instance, so a turn never waits on a cold start.
  min_instances = 1
  max_instances = 2
  cpu           = "2"
  # One process holds the harness, ADK and the three MCP servers. A 250,000-row
  # frame adds up to about 230 MiB a tool call (dfo-ai scripts/bench_frames.py),
  # so 2 GiB fits about six such calls beside the idle process, and 1 GiB about
  # two.
  memory = "2Gi"

  # Multi-step agent runs hold a request open past the module's 300 s default.
  timeout_seconds = 900

  startup_cpu_boost = true
  cpu_idle          = true

  # Keeps a conversation's requests on the instance that has its lease, so that
  # they rarely meet a 409. Conversation state is in Postgres
  # (session_store.tf).
  session_affinity = true

  allow_unauthenticated = true # provisional -- public until an auth model exists

  vpc_access = {
    network    = module.psc_network.network_id
    subnetwork = module.psc_network.subnetwork_id
  }

  # Caps old and new revisions together during a rollout. README, "Instance
  # cap", has the connection budget behind 2.
  service_max_instances = 2

  # IAM grants take effect some time after Terraform applies them, and the
  # revision must not take traffic before the runtime identity can log in to the
  # database (module README, "Ordering a revision on out-of-module resources").
  readiness_dependencies = [
    google_project_iam_member.ai_cloudsql_client.id,
    google_project_iam_member.ai_cloudsql_login.id,
    google_sql_provision_script.ai_sessions_revoke_public_connect.id,
    google_sql_provision_script.ai_sessions_schema_grant.id,
  ]
}

# The grant is here because the apis stack applies first and cannot name this
# account.
resource "google_cloud_run_v2_service_iam_member" "ai_apis_invoker" {
  project  = var.project_id
  location = var.region
  name     = var.apis_service_name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${module.ai_service.runtime_service_account_email}"
}
