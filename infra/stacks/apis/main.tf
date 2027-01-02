terraform {
  # 1.11 for the write-only arguments in datasets_first_party_principal.tf,
  # datasets_pin_principal.tf, live_refresh_principal.tf, caller_principal.tf,
  # caller_hmac_key.tf, share_import_principal.tf, and verify_principal.tf.
  required_version = ">= 1.11"

  required_providers {
    google = {
      # 7.24.0 introduced google_sql_provision_script (datasets_access.tf),
      # after 6.23.0 added secret_data_wo on google_secret_manager_secret_version.
      source  = "hashicorp/google"
      version = ">= 7.24.0"
    }
    random = {
      # 3.7.0 for the ephemeral random_password in
      # datasets_first_party_principal.tf, datasets_pin_principal.tf,
      # live_refresh_principal.tf, caller_principal.tf, caller_hmac_key.tf,
      # share_import_principal.tf, and verify_principal.tf.
      source  = "hashicorp/random"
      version = ">= 3.7.0"
    }
    time = {
      # time_sleep in graph_release.tf, origin_catalogue.tf, search_alert.tf
      # and search_catalogue.tf, closing the gap between a freshly created
      # log-based metric and Cloud Monitoring's own propagation of its
      # descriptor. No specific version feature needed; floored at latest.
      source  = "hashicorp/time"
      version = ">= 0.9.0"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

# Every Cloud Scheduler trigger in this stack depends on it: the graph
# release, origin catalogue, search catalogue and datasets maintenance ticks.
resource "google_project_service" "cloudscheduler" {
  project            = var.project_id
  service            = "cloudscheduler.googleapis.com"
  disable_on_destroy = false
}

# Every alert policy in this stack notifies the one channel
# var.alert_notification_channel names, a Slack channel made by hand in the
# console, so this stack holds no address. With the variable null, as in dev,
# the policies record incidents in Cloud Monitoring and notify no one.
data "google_monitoring_notification_channel" "alerts" {
  count = var.alert_notification_channel == null ? 0 : 1

  project      = var.project_id
  display_name = var.alert_notification_channel
}

locals {
  alert_notification_channels = data.google_monitoring_notification_channel.alerts[*].name

  # An incident notifies once when it opens. The graph release and catalogue
  # policies whose incidents stay open while a job is stuck repeat the
  # notification at this interval. Cloud Monitoring allows 30 minutes to 24 hours.
  alert_renotify_interval = "86400s"
}

# The service's invokers that no stack owns, such as a group of developers,
# read from a hand-made secret. The module holds the rules and this stack's
# schema, and scripts/bootstrap-principals.sh writes it.
module "principals" {
  source = "../../modules/principals-secret"

  project_id = var.project_id
  namespace  = var.namespace
  stack      = "apis"
}

locals {
  principals = module.principals.principals
}

# The service's Gemini API key secret, created outside Terraform and only
# referenced here. See var.gemini_api_key_secret_id.
data "google_secret_manager_secret" "gemini" {
  secret_id = var.gemini_api_key_secret_id
}

# TypeSafe's API key for the Jev binder, created by hand like the Gemini key.
# Read only when search_binder sends calls to Jev.
data "google_secret_manager_secret" "typesafe" {
  count     = var.search_binder == "gemini" ? 0 : 1
  secret_id = "${var.namespace}-typesafe-api-key"
}

# The dfo-apis CI image-deployer (provisioned in ../foundation) needs actAs on
# the runtime SA to push image-only revision updates; it's granted that
# per-SA below.
data "google_service_account" "apis_deployer" {
  account_id = "dfo-apis-deployer@${var.project_id}.iam.gserviceaccount.com"
}

# The dfo-ai CI deployer executes the reference gate Job before a deploy
# (datasets_reference_gate_job.tf).
data "google_service_account" "ai_deployer" {
  account_id = "dfo-ai-deployer@${var.project_id}.iam.gserviceaccount.com"
}

locals {
  # Share rendition settings with the worker and the maintenance Job's
  # render-ahead task so they generate the same public links.
  datasets_runtime_env = {
    DFO_PUBLIC_SITE_URL    = var.dfo_public_site_url
    DFO_SITE_DATASET_LINKS = "true"
  }
}

module "apis_service" {
  depends_on = [module.graph_document_check]

  source = "../../modules/cloud-run-service"

  project_id          = var.project_id
  region              = var.region
  deletion_protection = var.stateless_deletion_protection
  service_name        = "${var.namespace}-apis"
  bootstrap_image     = "gcr.io/cloudrun/hello"
  container_port      = 8080
  retained_secret_ids = var.gemini_api_key_retained_secret_ids
  secret_file_mounts  = local.token_verify_mount

  secret_env_vars = merge({
    # The engine warm-loads its Gemini client at startup, so a missing or
    # invalid key fails the revision immediately rather than on first request.
    GEMINI_API_KEY = { secret_id = data.google_secret_manager_secret.gemini.secret_id }

    # Authenticates the publish door only (datasets_api.doors.publish) — see
    # datasets_pin_principal.tf for the pin door's own value below.
    DATASETS_FIRST_PARTY_PRINCIPAL = {
      secret_id = google_secret_manager_secret.datasets_first_party_principal.secret_id
      # Pinned rather than latest so warm and new instances can never
      # disagree during a rotation; the pin moves with the version resource,
      # rolling the service in the same apply.
      version = google_secret_manager_secret_version.datasets_first_party_principal.version
    }

    # Authenticates the pin door only (datasets_api.doors.pin), a separate
    # value from DATASETS_FIRST_PARTY_PRINCIPAL above — see
    # datasets_pin_principal.tf.
    DATASETS_PIN_FIRST_PARTY_PRINCIPAL = {
      secret_id = google_secret_manager_secret.datasets_pin_principal.secret_id
      # Pinned rather than latest so warm and new instances can never
      # disagree during a rotation; the pin moves with the version resource,
      # rolling the service in the same apply.
      version = google_secret_manager_secret_version.datasets_pin_principal.version
    }

    # Authenticates the frame refresh and Presentation render routes a live
    # Studio share calls, a separate value from both datasets principals
    # above. See live_refresh_principal.tf.
    LIVE_REFRESH_PRINCIPAL = {
      secret_id = google_secret_manager_secret.live_refresh_principal.secret_id
      # Pinned so warm and new instances never disagree during a rotation.
      # The pin moves with the version resource, rolling the service in the
      # same apply.
      version = google_secret_manager_secret_version.live_refresh_principal.version
    }

    # Lets dfo-apis trust the x-dfo-caller header the website and dfo-ai send
    # beside it. See caller_principal.tf.
    DFO_CALLER_PRINCIPAL = {
      secret_id = google_secret_manager_secret.caller_principal.secret_id
      # Pinned so warm and new instances never disagree during a rotation.
      # The pin moves with the version resource, rolling the service in the
      # same apply.
      version = google_secret_manager_secret_version.caller_principal.version
    }

    # The key the website also mounts as CALLER_HMAC_KEY, so dfo-apis keys a
    # caller it sees directly by the same digest the website sends in
    # x-dfo-caller. See caller_hmac_key.tf.
    DFO_CALLER_HMAC_KEY = {
      secret_id = google_secret_manager_secret.caller_hmac_key.secret_id
      # Pinned so warm and new instances never disagree during a rotation.
      # The pin moves with the version resource, rolling the service in the
      # same apply.
      version = google_secret_manager_secret_version.caller_hmac_key.version
    }

    # Keys the query_hmac field of the search resolve log line. See
    # search_query_hmac_key.tf.
    SEARCH_QUERY_HMAC_KEY = {
      secret_id = google_secret_manager_secret.search_query_hmac_key.secret_id
      # Pinned so warm and new instances never disagree during a rotation.
      # The pin moves with the version resource, rolling the service in the
      # same apply.
      version = google_secret_manager_secret_version.search_query_hmac_key.version
    }

    # Authenticates the share import route the website's share migration Job
    # calls. See share_import_principal.tf.
    PRESENTATION_SHARE_IMPORT_PRINCIPAL = {
      secret_id = google_secret_manager_secret.share_import_principal.secret_id
      # Pinned so warm and new instances never disagree during a rotation.
      # The pin moves with the version resource, rolling the service in the
      # same apply.
      version = google_secret_manager_secret_version.share_import_principal.version
    }

    # Authenticates the analysis verify route and the Presentation share
    # sample the telemetry stack's replay Job calls. See verify_principal.tf.
    VERIFY_PRINCIPAL = {
      secret_id = google_secret_manager_secret.verify_principal.secret_id
      # Pinned so warm and new instances never disagree during a rotation.
      # The pin moves with the version resource, rolling the service in the
      # same apply.
      version = google_secret_manager_secret_version.verify_principal.version
    }
    }, {
    # Mounted only when search_binder sends calls to Jev, so a gemini
    # environment needs no TypeSafe secret.
    for name, secret_id in { TYPESAFE_API_KEY = one(data.google_secret_manager_secret.typesafe[*].secret_id) } :
    name => { secret_id = secret_id } if var.search_binder != "gemini"
  }, local.records_principal_secret_env)

  env_vars = merge({
    # The project Cloud Logging's trace field names. dfo-apis writes JSON log
    # lines carrying logging.googleapis.com/trace, which needs it, and Cloud
    # Run does not set it.
    GOOGLE_CLOUD_PROJECT = var.project_id

    SEARCH_GRAPH_BASE   = var.search_graph_base
    SEARCH_ENGINE_MODEL = var.search_engine_model
    DFO_CORS_ORIGINS    = var.dfo_cors_origins

    DFO_SPEND_CEILING_USD = tostring(var.model_spend_ceiling_usd)

    # TYPESAFE_API_KEY above is mounted whenever SEARCH_BINDER is not gemini.
    SEARCH_BINDER          = var.search_binder
    SEARCH_JEV_TRAFFIC_PCT = tostring(var.search_jev_traffic_pct)

    DATASETS_GRAPH_BASE_URL = var.datasets_graph_base_url
    DATASETS_SDMX_BASE_URL  = var.datasets_sdmx_base_url

    # The UN System Data Commons for every surface, from the variable the
    # origin catalogue job reads too (origin_catalogue.tf).
    UN_GRAPH_BASE_URL = var.un_graph_base_url

    # dfo-apis mounts the Datasets surface only when this reads "1" or
    # "true". Every other value, including unset, leaves it unmounted.
    DFO_DATASETS_SURFACE = var.dfo_datasets_surface

    GRAPH_DCP_BASE_URL = var.graph_dcp_base_url

    # Concurrent DCP reads the Graph surface runs on each instance. The
    # dfo-apis default of 4 is filled by a burst of the website's source
    # documentation reads.
    GRAPH_NODE_POOL_SIZE = "16"

    # dfo-apis mounts the Graph surface only when this reads "1" or "true".
    # Every other value, including unset, leaves it unmounted. Its lifespan
    # requires GRAPH_DCP_BASE_URL above to already be set, or the service
    # fails to serve any request at all, not just Graph requests.
    DFO_GRAPH_SURFACE = var.dfo_graph_surface

    # Full Cloud Run resource name of the DC service, whose serving revision
    # dfo-apis reads as its graph-generation cache token. Built from the same
    # var.datacommons_service_name that graph_generation_access.tf grants on.
    DFO_GRAPH_GENERATION_SERVICE = local.datacommons_service_resource

    # dfo-apis mounts the Skills surface at /api/skills only when this reads
    # "1" or "true". Every other value, including unset, leaves it unmounted.
    # The surface reuses Search's graph client, so this is its only variable.
    DFO_SKILLS_SURFACE = var.dfo_skills_surface

    # The same variables datasets_access.tf's bucket grants target, so the
    # env var and the grant always name one bucket.
    DATASETS_ARTIFACT_BUCKET_WORKING = var.datasets_working_bucket_name
    DATASETS_ARTIFACT_BUCKET_PINNED  = var.datasets_pinned_bucket_name

    # The runtime database path. Setting the connection name is what routes
    # the app through the Cloud SQL connector rather than plain TCP, and the
    # connector authenticates as the runtime service account over IAM, so
    # there is no password variable here. The username reads the same
    # resource that creates the Postgres role, so the name the app logs in
    # as and the role on the instance stay one value.
    DATASET_STORE_INSTANCE_CONNECTION_NAME = var.platform_postgres_connection_name
    DATASET_STORE_RUNTIME_DB_USER          = google_sql_user.datasets_runtime.name

    # dfo-apis mounts the Presentation surface only when this reads "1" or
    # "true". Every other value, including unset, leaves it unmounted. Its
    # lifespan opens a pool against the presentation database and expects the
    # schema presentation_migrate applies, or the service fails to serve any
    # request at all, not just Presentation requests.
    DFO_PRESENTATION_SURFACE = var.dfo_presentation_surface

    # Same instance as the datasets connection above, and the same runtime
    # Postgres role: Presentation runs inside this same service, as this same
    # runtime service account, so Cloud SQL derives the identical role from
    # its email. No new google_sql_user for it.
    PRESENTATION_STORE_INSTANCE_CONNECTION_NAME = var.platform_postgres_connection_name
    PRESENTATION_STORE_RUNTIME_DB_USER          = google_sql_user.datasets_runtime.name

    # Concurrent component reads the Presentation surface runs on each
    # instance. The website checks every data card of a canvas at once when it
    # creates a live link, up to its LIVE_SHARE_MAX_DATA_CARDS of 20, and
    # dfo-apis answers each read past this limit with an immediate 503. The
    # dfo-apis default is 4.
    PRESENTATION_COMPONENTS_MAX_CONCURRENCY = "20"

    # origin_catalogue.tf's bucket. The service raises at startup when no
    # published catalogue can be loaded.
    ORIGIN_CATALOGUE_URI = "gs://${google_storage_bucket.origin_catalogue.name}/"

    # search_catalogue.tf's bucket, which GET /api/search/catalogue serves.
    SEARCH_CATALOGUE_URI = "gs://${google_storage_bucket.search_catalogue.name}/"

    # datasets_worker.tf. The mint door reads these three to enqueue an
    # over-budget operation: where to dispatch the run request, which
    # identity to mint the OIDC token as, and which queue to enqueue onto.
    # DFO_WORKER_URL reads local.datasets_worker_url rather than
    # google_cloud_run_v2_service.datasets_worker.uri: that same local is
    # what the worker service mounts on itself (it cannot reference its own
    # .uri — see datasets_worker.tf), so this value and the one the worker
    # sees on itself are always the same string by construction.
    DFO_WORKER_URL                     = local.datasets_worker_url
    DFO_WORKER_INVOKER_SERVICE_ACCOUNT = google_service_account.datasets_worker_invoker.email
    DFO_TASKS_QUEUE                    = google_cloud_tasks_queue.datasets_worker.id
    # The queue v2 builds asked at priority=background go to, one at a time
    # (datasets_worker.tf).
    DFO_TASKS_BACKGROUND_QUEUE = google_cloud_tasks_queue.datasets_worker_background.id

    # dfo-apis's deadline for one submission of an operation
    # (datasets_worker.tf), built from the locals the queue's retry_config
    # reads, so it moves with the queue's attempts, backoff and concurrency.
    DATASETS_OPERATION_DEADLINE_SECONDS = tostring(local.datasets_operation_deadline_seconds)

    # The queue's max_attempts (datasets_worker.tf), from the local its
    # retry_config reads.
    DATASETS_OPERATION_MAX_ATTEMPTS = tostring(local.datasets_retry_max_attempts)

    # The backlog dfo-apis admits, which sets the queue wait inside the
    # operation deadline above.
    DATASETS_OPERATION_BACKLOG_MAX = tostring(local.datasets_operation_backlog_max)
    },
    local.datasets_runtime_env,
    local.token_verify_env,
    # Every v2 setting, on or off, as each environment's tfvars lists it, and
    # the principal group.
    local.v2_container_env,
    local.v1_notices_env,
    # graph_release.tf's bucket, once var.graph_release_serving is true. The
    # service loads the release the pointer names at startup and refuses to
    # start when none is published, so it stays unset until the builder has
    # published in this environment.
    var.graph_release_serving ? { GRAPH_RELEASE_URI = "gs://${google_storage_bucket.graph_release.name}/" } : {},
    # Serve the code index and coverage from that release, once
    # var.graph_release_coverage is true.
    var.graph_release_coverage ? { GRAPH_RELEASE_COVERAGE = "1" } : {},
    var.search_measurement ? { DFO_REQUEST_METRICS = "true", DFO_STARTUP_TIMINGS = "true" } : {},
    var.warm_before_ready ? {
      ORIGIN_CATALOGUE_UN_SYSTEM_ENABLED = tostring(local.document_un_enabled)
      DFO_WARM_BEFORE_READY              = "true"
      DFO_WARM_COLD_FALLBACK             = "true"
    } : {},
    var.graph_bound_reads ? { DFO_GRAPH_BOUND_READS = "true", DFO_GRAPH_HEDGE_P90_MS = jsonencode(var.graph_hedge_p90_ms) } : {},
    var.search_stream_accepted ? { SEARCH_STREAM_ACCEPTED = "true" } : {},
    # Read the origin catalogue from that release too, once
    # var.graph_release_origin is true.
    var.graph_release_origin ? { GRAPH_RELEASE_ORIGIN = "1" } : {},
    # Sets the size of the Jev call semaphore in each process, once
    # var.search_jev_max_concurrency is set. Unset leaves the dfo-apis default.
    var.search_jev_max_concurrency != null ? { SEARCH_JEV_MAX_CONCURRENCY = tostring(var.search_jev_max_concurrency) } : {},
    # On the API alone: the worker and the maintenance Job admit one frame
    # holder at a time and size that themselves.
    var.datasets_materialise_budget_bytes != null ? { DATASETS_MATERIALISE_BUDGET_BYTES = tostring(var.datasets_materialise_budget_bytes) } : {},
    # The publish and recipe routes refuse a version 1 recipe the rewrite
    # cannot bring to version 2, once var.datasets_recipe_write_fence is true.
    var.datasets_recipe_write_fence ? { DATASETS_RECIPE_WRITE_FENCE = "true" } : {},
    # The analysis route refuses a derived root whose recipe is not at
    # version 2, once var.datasets_analysis_refuse_unmigrated_recipes is true.
    var.datasets_analysis_refuse_unmigrated_recipes ? { DATASETS_ANALYSIS_REFUSE_UNMIGRATED_RECIPES = "true" } : {},
    # The search query parser's URL, model id and call timeout, once
    # var.parser_service is set (parser_service.tf). Unset, dfo-apis reads
    # every raw_text query with the Gemini fallback.
    local.parser_service_env
  )

  deployer_members = ["serviceAccount:${data.google_service_account.apis_deployer.email}"]

  min_instances = var.apis_min_instances
  max_instances = var.apis_max_instances
  # Combined cap across the revisions that receive traffic, the number the
  # platform stack's max_connections budget counts.
  service_max_instances   = var.apis_max_instances
  max_request_concurrency = var.apis_max_request_concurrency
  cpu                     = var.apis_cpu

  # The coverage-backed Search/Datasets surfaces keep an Arrow index in
  # memory and can temporarily hold both the old and new index during a
  # recheck.
  memory = var.apis_memory

  timeout_seconds = 300

  startup_cpu_boost = true
  cpu_idle          = !(var.apis_cpu_always_allocated || var.warm_before_ready)
  startup_http_probe = var.warm_before_ready ? {
    path              = "/readyz"
    period_seconds    = 2
    timeout_seconds   = 2
    failure_threshold = 120
  } : null

  # Cloud Run takes one liveness probe per container, so at most one of these
  # is set. The refresh route swaps to a new graph release or origin catalogue
  # build inside the probe's request, which holds the instance's CPU for the
  # whole swap. It answers within 50 seconds, and answers 200 when a swap
  # fails.
  liveness_http_probe = var.apis_refresh_probe ? {
    path              = "/internal/refresh"
    period_seconds    = 60
    timeout_seconds   = 60
    failure_threshold = 5
    } : var.apis_liveness_probe ? {
    path              = "/livez"
    period_seconds    = 10
    timeout_seconds   = 2
    failure_threshold = 3
  } : null

  allow_unauthenticated = var.allow_unauthenticated

  # Direct VPC egress onto this stack's own PSC subnet (network.tf) — the path
  # to the shared Cloud SQL instance the Datasets API's grants in
  # datasets_access.tf assume.
  vpc_access = {
    network    = module.psc_network.network_id
    subnetwork = module.psc_network.subnetwork_id
  }

  # The service enqueues on both worker queues and names the invoker identity
  # as each task's OIDC principal (datasets_worker.tf), so a revision waits
  # for those grants. A module-level depends_on would close a cycle through
  # runtime_service_account_email. See the module README's "Ordering a
  # revision on out-of-module resources" section.
  readiness_dependencies = [
    google_cloud_tasks_queue_iam_member.datasets_worker_queue_enqueuer.id,
    google_cloud_tasks_queue_iam_member.datasets_worker_background_queue_enqueuer.id,
    google_service_account_iam_member.datasets_worker_invoker_act_as.id,
  ]
}

# Each member in the principals secret's invokers object, keyed by label, gets
# roles/run.invoker here and roles/run.viewer below. The schema accepts only
# group: and user: members, so each entry names a person or a group of people,
# who reach the service through `gcloud run services proxy`. A person who also
# holds either role through a hand-made binding loses it when the entry is
# removed, so grant people through the secret only.
# Every machine caller's grant sits beside the account it names: eval_reader.tf's
# and sdk_e2e.tf's in the dev apis stack, and the website and ai runtime
# accounts' in those stacks, which apply after this one.
resource "google_cloud_run_v2_service_iam_member" "apis_invoker" {
  for_each = toset(nonsensitive(keys(local.principals.invokers)))
  project  = var.project_id
  location = var.region
  name     = module.apis_service.service_name
  role     = "roles/run.invoker"
  member   = local.principals.invokers[each.key]
}

# `gcloud run services proxy` reads the service (run.services.get) before it
# proxies, and roles/run.invoker lacks that permission, so a person who reaches
# the service through the proxy needs the viewer role as well.
resource "google_cloud_run_v2_service_iam_member" "apis_viewer" {
  for_each = toset(nonsensitive(keys(local.principals.invokers)))
  project  = var.project_id
  location = var.region
  name     = module.apis_service.service_name
  role     = "roles/run.viewer"
  member   = local.principals.invokers[each.key]
}

# dfo-apis's deploy workflow calls the service once the new revision serves,
# to warm it: the Search, Skills and Graph surfaces build the skills index
# and the Graph schema beside serving, and Cloud Run throttles the CPU of an
# instance with no request in flight, so a revision nobody calls stalls those
# builds until the first readers arrive and pay for them. The grant names
# this one service. The workflow authenticates as the deployer through WIF
# and mints the ID token through the IAM Credentials generateIdToken call as
# the deployer itself, which needs iam.serviceAccounts.getOpenIdToken on the
# account; an account lacks it on itself by default, as sdk_e2e.tf records.
resource "google_cloud_run_v2_service_iam_member" "apis_deployer_invoker" {
  project  = var.project_id
  location = var.region
  name     = module.apis_service.service_name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${data.google_service_account.apis_deployer.email}"
}

resource "google_service_account_iam_member" "apis_deployer_self_id_token" {
  service_account_id = data.google_service_account.apis_deployer.name
  role               = "roles/iam.serviceAccountOpenIdTokenCreator"
  member             = "serviceAccount:${data.google_service_account.apis_deployer.email}"
}

# The tag the apis service is running, read fresh on every plan and
# apply rather than embedded as a literal. This is what graph_release.tf,
# datasets_worker.tf, datasets_migrate_job.tf, and presentation_migrate_job.tf
# bootstrap their own resources from instead of each carrying a tag of its
# own: the deploy pipeline always builds one image per commit for the whole
# app, so whatever tag apis is currently serving already carries
# dataset_store, presentation_store, and graph_release.job alike, and is
# guaranteed to still be in Artifact Registry (Cloud Run couldn't be serving
# it otherwise). A stack that has never seen a real deploy reads this as
# module.apis_service's own "gcr.io/cloudrun/hello" bootstrap placeholder,
# which is expected: that first deploy is a manual bootstrap step regardless
# of what a sibling resource's own image argument reads.
locals {
  live_apis_image = module.apis_service.image
}
