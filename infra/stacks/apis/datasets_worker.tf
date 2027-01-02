# Runs Datasets mints over the synchronous budget, one per instance, which Cloud
# Tasks dispatches with an OIDC token. Declared directly because
# ../../modules/cloud-run-service has no ingress input and always creates its
# own runtime account.

data "google_project" "current" {
  project_id = var.project_id
}

# Cloud Run's deterministic URL. The worker needs its own URL in its env, and
# reading `uri` there is a dependency cycle. main.tf reads this local too, so
# the two services agree on the URL. Its DNS segment, service name and project
# number, has a limit of 63 characters.
locals {
  datasets_worker_service_name = "${var.namespace}-datasets-worker"
  datasets_worker_url          = "https://${local.datasets_worker_service_name}-${data.google_project.current.number}.${var.region}.run.app"

  datasets_worker_dispatch_concurrency = 4

  # dfo-apis's lease on a claimed operation, counted from claimed_at: a 1,500 s
  # work deadline plus 120 s of grace. A delivery inside the lease answers 409,
  # and only a later one can claim again.
  datasets_operation_run_deadline_seconds = 1620

  # What dfo-apis sets on every task, and Cloud Tasks' limit for an HTTP target.
  datasets_dispatch_deadline_seconds = 1800

  # Allows for clock skew between Cloud Tasks and Postgres, so that the first
  # retry falls outside the lease.
  datasets_retry_margin_seconds = 60

  datasets_retry_max_attempts = 3

  datasets_retry_backoff_seconds = local.datasets_operation_run_deadline_seconds + local.datasets_retry_margin_seconds

  # dfo-apis refuses a mint over this many queued or running operations.
  datasets_operation_backlog_max = 20

  # The wait for a dispatch slot behind a full backlog. Retries of other tasks
  # compete for the slots, so every delivery can meet it.
  datasets_queue_wait_seconds = ceil(local.datasets_operation_backlog_max / local.datasets_worker_dispatch_concurrency) * local.datasets_dispatch_deadline_seconds

  # dfo-apis's deadline for one submission, counted from the dispatch. After it
  # the operation fails retryable at the next poll, a later delivery does not
  # run, and the backlog stops counting the row. The queue can still have the
  # task. The value lets every delivery wait behind a full backlog and run to
  # its dispatch deadline:
  # 3 * (9,000 + 1,800) + 2 * 1,680 + 240 = 36,000 s.
  datasets_operation_deadline_seconds = (local.datasets_retry_max_attempts * (local.datasets_queue_wait_seconds + local.datasets_dispatch_deadline_seconds)
  + (local.datasets_retry_max_attempts - 1) * local.datasets_retry_backoff_seconds + 240)
}

# Separate from the apis runtime account, which can read the Gemini key and the
# publish and pin principals. The worker needs none of them.
resource "google_service_account" "datasets_worker" {
  project      = var.project_id
  account_id   = "${var.namespace}-datasets-worker-run"
  display_name = "Datasets async worker runtime"
}

# The same create and view as the synchronous door, and no delete.
resource "google_storage_bucket_iam_member" "datasets_worker_working_creator" {
  bucket = var.datasets_working_bucket_name
  role   = "roles/storage.objectCreator"
  member = google_service_account.datasets_worker.member
}

resource "google_storage_bucket_iam_member" "datasets_worker_working_viewer" {
  bucket = var.datasets_working_bucket_name
  role   = "roles/storage.objectViewer"
  member = google_service_account.datasets_worker.member
}

resource "google_storage_bucket_iam_member" "datasets_worker_pinned_creator" {
  bucket = var.datasets_pinned_bucket_name
  role   = "roles/storage.objectCreator"
  member = google_service_account.datasets_worker.member
}

resource "google_storage_bucket_iam_member" "datasets_worker_pinned_viewer" {
  bucket = var.datasets_pinned_bucket_name
  role   = "roles/storage.objectViewer"
  member = google_service_account.datasets_worker.member
}

# Without the Data API's executeSql, as in datasets_access.tf.
resource "google_project_iam_member" "datasets_worker_cloudsql_client" {
  project = var.project_id
  role    = "roles/cloudsql.client"
  member  = google_service_account.datasets_worker.member
}

resource "google_project_iam_member" "datasets_worker_cloudsql_instance_user" {
  project = var.project_id
  role    = google_project_iam_custom_role.cloudsql_login_only.id
  member  = google_service_account.datasets_worker.member
}

resource "google_sql_user" "datasets_worker_runtime" {
  name     = trimsuffix(google_service_account.datasets_worker.email, ".gserviceaccount.com")
  instance = var.platform_postgres_instance_name
  type     = "CLOUD_IAM_SERVICE_ACCOUNT"

  deletion_policy = "ABANDON"
}

# dataset_store migration 0012_worker_role.sql makes this user a member of the
# runtime role, whose schema privileges it inherits, so this stack grants none.

# V4 signed URLs go through IAM signBlob, as in datasets_access.tf.
resource "google_service_account_iam_member" "datasets_worker_token_creator" {
  service_account_id = "projects/${var.project_id}/serviceAccounts/${google_service_account.datasets_worker.email}"
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "serviceAccount:${google_service_account.datasets_worker.email}"
}

resource "google_service_account_iam_member" "datasets_worker_deployer_act_as" {
  service_account_id = google_service_account.datasets_worker.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${data.google_service_account.apis_deployer.email}"
}

output "datasets_worker_runtime_service_account_email" {
  description = "Email of the worker's own runtime identity — distinct from the apis service's runtime SA, granted no secret access."
  value       = google_service_account.datasets_worker.email
}

resource "google_project_service" "cloudtasks" {
  project            = var.project_id
  service            = "cloudtasks.googleapis.com"
  disable_on_destroy = false
}

# A placeholder, not local.live_apis_image: creating the service starts a
# revision that must serve at once, and the live image can predate the worker
# surface. The deploy pipeline then sets a dfo-apis image.
variable "datasets_worker_bootstrap_image" {
  description = "Image the worker service is created with. The deploy pipeline replaces it with an image-only `gcloud run services update --image` call before it starts routing tasks."
  type        = string
  default     = "gcr.io/cloudrun/hello"
}

resource "google_cloud_run_v2_service" "datasets_worker" {
  name     = local.datasets_worker_service_name
  location = var.region
  project  = var.project_id

  deletion_protection = var.stateless_deletion_protection

  # Across old and new revisions in a rollout, so that the platform stack's
  # max_connections budget covers it. The limit in the template is per revision.
  scaling {
    max_instance_count = 4
  }

  # Cloud Tasks in the same project counts as internal. The app also checks the
  # OIDC token's audience and email.
  ingress = "INGRESS_TRAFFIC_INTERNAL_ONLY"

  template {
    service_account = google_service_account.datasets_worker.email

    scaling {
      min_instance_count = var.datasets_worker_min_instances
      # Equal to the queue's max_concurrent_dispatches at one operation per
      # instance, so tasks wait in Cloud Tasks and not at Cloud Run.
      max_instance_count = 4
    }

    # A run keeps frame chunks, writer buffers and an SDMX fetch in memory, and
    # a second one would double them.
    max_instance_request_concurrency = 1

    # Just above Cloud Tasks' dispatch deadline of 1,800 s, so Cloud Run never
    # cancels a request that Cloud Tasks still waits on.
    timeout = "1860s"

    containers {
      image = var.datasets_worker_bootstrap_image

      ports {
        container_port = 8080
      }

      resources {
        limits = {
          cpu = "2"
          # dfo-apis prices a render at up to 3,358 MiB and the idle process
          # uses about 1,190 MiB, so 4 GiB is too little.
          memory = "6Gi"
        }
        cpu_idle          = true
        startup_cpu_boost = true
      }

      # Mounts only POST /internal/datasets/operations/{id}/run, so the worker
      # needs no Gemini key and no door principal.
      env {
        name  = "DFO_WORKER_SURFACE"
        value = "1"
      }

      dynamic "env" {
        for_each = var.search_measurement ? [true] : []
        content {
          name  = "DFO_REQUEST_METRICS"
          value = "true"
        }
      }

      # Cloud Run does not set it, and without it log lines have no trace field.
      env {
        name  = "GOOGLE_CLOUD_PROJECT"
        value = var.project_id
      }

      # The graph-derived caches key on this service's serving revision. Without
      # it every cache runs under the unknown generation.
      env {
        name  = "DFO_GRAPH_GENERATION_SERVICE"
        value = local.datacommons_service_resource
      }

      # The same values as the apis service, so a mint gives the same result on
      # either.
      env {
        name  = "DATASETS_GRAPH_BASE_URL"
        value = var.datasets_graph_base_url
      }

      env {
        name  = "DATASETS_SDMX_BASE_URL"
        value = var.datasets_sdmx_base_url
      }

      env {
        name  = "UN_GRAPH_BASE_URL"
        value = var.un_graph_base_url
      }

      # dfo_apis.app imports the search engine, whose settings refuse to load
      # without this value. The worker serves no search.
      env {
        name  = "SEARCH_GRAPH_BASE"
        value = var.search_graph_base
      }

      env {
        name  = "DATASETS_ARTIFACT_BUCKET_WORKING"
        value = var.datasets_working_bucket_name
      }

      env {
        name  = "DATASETS_ARTIFACT_BUCKET_PINNED"
        value = var.datasets_pinned_bucket_name
      }

      env {
        name  = "DATASET_STORE_INSTANCE_CONNECTION_NAME"
        value = var.platform_postgres_connection_name
      }

      env {
        name  = "DATASET_STORE_RUNTIME_DB_USER"
        value = google_sql_user.datasets_worker_runtime.name
      }

      # A v2 `pass` job moves live share slots to a dataset's new head, in the
      # Presentation database. The worker's membership in the runtime role
      # covers CONNECT and DML there, so it needs no further grant.
      env {
        name  = "PRESENTATION_STORE_INSTANCE_CONNECTION_NAME"
        value = var.platform_postgres_connection_name
      }

      env {
        name  = "PRESENTATION_STORE_RUNTIME_DB_USER"
        value = google_sql_user.datasets_worker_runtime.name
      }

      env {
        name  = "ORIGIN_CATALOGUE_URI"
        value = "gs://${google_storage_bucket.origin_catalogue.name}/"
      }

      dynamic "env" {
        for_each = var.graph_release_serving ? [1] : []
        content {
          name  = "GRAPH_RELEASE_URI"
          value = "gs://${google_storage_bucket.graph_release.name}/"
        }
      }

      dynamic "env" {
        for_each = var.graph_release_coverage ? [1] : []
        content {
          name  = "GRAPH_RELEASE_COVERAGE"
          value = "1"
        }
      }

      dynamic "env" {
        for_each = var.graph_release_origin ? [1] : []
        content {
          name  = "GRAPH_RELEASE_ORIGIN"
          value = "1"
        }
      }

      dynamic "env" {
        for_each = local.v2_container_env
        content {
          name  = env.key
          value = env.value
        }
      }

      dynamic "env" {
        for_each = local.datasets_runtime_env
        content {
          name  = env.key
          value = env.value
        }
      }

      # The shared config module reads both values on every surface, also here.
      env {
        name  = "DFO_WORKER_URL"
        value = local.datasets_worker_url
      }

      env {
        name  = "DFO_WORKER_INVOKER_SERVICE_ACCOUNT"
        value = google_service_account.datasets_worker_invoker.email
      }

      # A run that fails transiently releases its row, and the worker queues a
      # new task 60 s ahead. Without this value it answers 503, and the retry
      # waits out the queue's backoff of 1,680 s, which is meant for a worker
      # that died with its lease.
      env {
        name  = "DFO_TASKS_QUEUE"
        value = google_cloud_tasks_queue.datasets_worker.id
      }

      env {
        name  = "DFO_TASKS_BACKGROUND_QUEUE"
        value = google_cloud_tasks_queue.datasets_worker_background.id
      }

      env {
        name  = "DATASETS_OPERATION_DEADLINE_SECONDS"
        value = tostring(local.datasets_operation_deadline_seconds)
      }

      env {
        name  = "DATASETS_OPERATION_MAX_ATTEMPTS"
        value = tostring(local.datasets_retry_max_attempts)
      }

      env {
        name  = "DATASETS_OPERATION_BACKLOG_MAX"
        value = tostring(local.datasets_operation_backlog_max)
      }
    }

    vpc_access {
      egress = "PRIVATE_RANGES_ONLY"
      network_interfaces {
        network    = module.psc_network.network_id
        subnetwork = module.psc_network.subnetwork_id
      }
    }
  }

  lifecycle {
    ignore_changes = [
      template[0].containers[0].image,
      client,
      client_version,
    ]
  }

  # The grants that startup, a retry and a v2 job's next task need. Without this
  # order Terraform can create the revision first, and a revision on a real
  # image fails its startup probe when a grant is missing.
  depends_on = [
    google_storage_bucket_iam_member.datasets_worker_working_creator,
    google_storage_bucket_iam_member.datasets_worker_working_viewer,
    google_storage_bucket_iam_member.datasets_worker_pinned_creator,
    google_storage_bucket_iam_member.datasets_worker_pinned_viewer,
    google_project_iam_member.datasets_worker_cloudsql_client,
    google_project_iam_member.datasets_worker_cloudsql_instance_user,
    google_sql_user.datasets_worker_runtime,
    google_service_account_iam_member.datasets_worker_token_creator,
    google_cloud_run_v2_service_iam_member.graph_generation_dc_viewer_worker,
    google_cloud_tasks_queue_iam_member.datasets_worker_queue_enqueuer_worker,
    google_cloud_tasks_queue_iam_member.datasets_worker_background_queue_enqueuer_worker,
    google_service_account_iam_member.datasets_worker_invoker_act_as_worker,
  ]
}

# No allUsers: Cloud Tasks is the only caller, as the invoker identity.
resource "google_cloud_run_v2_service_iam_member" "datasets_worker_invoker" {
  project  = google_cloud_run_v2_service.datasets_worker.project
  location = google_cloud_run_v2_service.datasets_worker.location
  name     = google_cloud_run_v2_service.datasets_worker.name
  role     = "roles/run.invoker"
  member   = google_service_account.datasets_worker_invoker.member
}

resource "google_cloud_run_v2_service_iam_member" "datasets_worker_deployer_run_developer" {
  project  = google_cloud_run_v2_service.datasets_worker.project
  location = google_cloud_run_v2_service.datasets_worker.location
  name     = google_cloud_run_v2_service.datasets_worker.name
  role     = "roles/run.developer"
  member   = "serviceAccount:${data.google_service_account.apis_deployer.email}"
}

output "datasets_worker_service_name" {
  description = "Cloud Run service name of the async worker."
  value       = google_cloud_run_v2_service.datasets_worker.name
}

output "datasets_worker_service_url" {
  description = "URL of the async worker service. dfo-apis's DFO_WORKER_URL (main.tf) reads this; it answers only inside the project (INGRESS_TRAFFIC_INTERNAL_ONLY) and only to the invoker identity below."
  value       = google_cloud_run_v2_service.datasets_worker.uri
}

# Cloud Tasks mints its OIDC tokens as this account. Nothing runs as it, and it
# has no other grant.
resource "google_service_account" "datasets_worker_invoker" {
  project      = var.project_id
  account_id   = "${var.namespace}-worker-invoker"
  display_name = "Datasets async worker Cloud Tasks invoker"
}

# The apis runtime account names the invoker as the task's OIDC account. Scoped
# to this one account: at project level the role would let it impersonate every
# service account in the project.
resource "google_service_account_iam_member" "datasets_worker_invoker_act_as" {
  service_account_id = google_service_account.datasets_worker_invoker.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${module.apis_service.runtime_service_account_email}"
}

resource "google_service_account_iam_member" "datasets_worker_invoker_act_as_worker" {
  service_account_id = google_service_account.datasets_worker_invoker.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.datasets_worker.email}"
}

output "datasets_worker_invoker_service_account_email" {
  description = "Email of the Cloud Tasks OIDC invoker identity. dfo-apis's DFO_WORKER_INVOKER_SERVICE_ACCOUNT (main.tf) reads this when it creates a task, and the worker's app-level OIDC check verifies an incoming token's email against it."
  value       = google_service_account.datasets_worker_invoker.email
}

# dfo-apis sets dispatch_deadline on each task, since a queue has no such field.
resource "google_cloud_tasks_queue" "datasets_worker" {
  name     = "${var.namespace}-datasets-worker"
  project  = var.project_id
  location = var.region

  rate_limits {
    # Also bounds the worker's load on the shared mixer.
    max_concurrent_dispatches = local.datasets_worker_dispatch_concurrency
    max_dispatches_per_second = 4
  }

  retry_config {
    # The worker's lease makes a retry safe, and these bounds stop an operation
    # that always fails from retrying forever.
    # min_backoff must exceed dfo-apis's lease (1,620 s). A worker can die the
    # instant it claims, and a retry inside the lease gets a 409 and uses up an
    # attempt. max_backoff equals min_backoff, so every retry has the same gap.
    # max_doublings is Cloud Tasks' default: the provider sends no zero, so a 0
    # here would show as a change in every plan.
    # Cloud Tasks stops only when max_attempts is reached and max_retry_duration
    # has passed. The duration is therefore the earliest start of the last
    # attempt, (max_attempts - 1) * min_backoff = 3,360 s. A longer one would
    # add attempts.
    max_attempts       = local.datasets_retry_max_attempts
    max_retry_duration = "${(local.datasets_retry_max_attempts - 1) * local.datasets_retry_backoff_seconds}s"
    min_backoff        = "${local.datasets_retry_backoff_seconds}s"
    max_backoff        = "${local.datasets_retry_backoff_seconds}s"
    max_doublings      = 16
  }

  depends_on = [google_project_service.cloudtasks]
}

resource "google_cloud_tasks_queue_iam_member" "datasets_worker_queue_enqueuer" {
  project  = google_cloud_tasks_queue.datasets_worker.project
  location = google_cloud_tasks_queue.datasets_worker.location
  name     = google_cloud_tasks_queue.datasets_worker.name
  role     = "roles/cloudtasks.enqueuer"
  member   = "serviceAccount:${module.apis_service.runtime_service_account_email}"
}

resource "google_cloud_tasks_queue_iam_member" "datasets_worker_queue_enqueuer_worker" {
  project  = google_cloud_tasks_queue.datasets_worker.project
  location = google_cloud_tasks_queue.datasets_worker.location
  name     = google_cloud_tasks_queue.datasets_worker.name
  role     = "roles/cloudtasks.enqueuer"
  member   = "serviceAccount:${google_service_account.datasets_worker.email}"
}

# Takes the v2 builds asked at priority=background, one at a time, so that the
# Studio harness's early builds never use more than one worker instance. A
# background build that a foreground request joins goes to the queue above. The
# same worker lease bounds a retry here. A worker that hangs blocks this queue
# for the dispatch deadline of 1,800 s.
resource "google_cloud_tasks_queue" "datasets_worker_background" {
  name     = "${var.namespace}-datasets-worker-background"
  project  = var.project_id
  location = var.region

  rate_limits {
    max_concurrent_dispatches = 1
    max_dispatches_per_second = 1
  }

  retry_config {
    max_attempts       = local.datasets_retry_max_attempts
    max_retry_duration = "${(local.datasets_retry_max_attempts - 1) * local.datasets_retry_backoff_seconds}s"
    min_backoff        = "${local.datasets_retry_backoff_seconds}s"
    max_backoff        = "${local.datasets_retry_backoff_seconds}s"
    max_doublings      = 16
  }

  depends_on = [google_project_service.cloudtasks]
}

# The maintenance Job also runs as this account, and its recover task dispatches
# background builds again.
resource "google_cloud_tasks_queue_iam_member" "datasets_worker_background_queue_enqueuer" {
  project  = google_cloud_tasks_queue.datasets_worker_background.project
  location = google_cloud_tasks_queue.datasets_worker_background.location
  name     = google_cloud_tasks_queue.datasets_worker_background.name
  role     = "roles/cloudtasks.enqueuer"
  member   = "serviceAccount:${module.apis_service.runtime_service_account_email}"
}

resource "google_cloud_tasks_queue_iam_member" "datasets_worker_background_queue_enqueuer_worker" {
  project  = google_cloud_tasks_queue.datasets_worker_background.project
  location = google_cloud_tasks_queue.datasets_worker_background.location
  name     = google_cloud_tasks_queue.datasets_worker_background.name
  role     = "roles/cloudtasks.enqueuer"
  member   = "serviceAccount:${google_service_account.datasets_worker.email}"
}

# The maintenance Job's recover task asks each queue whether a v2 job's task
# still exists before it dispatches the job again. A denied lookup fails the
# run. The Job runs as the apis runtime account.
resource "google_cloud_tasks_queue_iam_member" "datasets_worker_queue_viewer" {
  project  = google_cloud_tasks_queue.datasets_worker.project
  location = google_cloud_tasks_queue.datasets_worker.location
  name     = google_cloud_tasks_queue.datasets_worker.name
  role     = "roles/cloudtasks.viewer"
  member   = "serviceAccount:${module.apis_service.runtime_service_account_email}"
}

resource "google_cloud_tasks_queue_iam_member" "datasets_worker_background_queue_viewer" {
  project  = google_cloud_tasks_queue.datasets_worker_background.project
  location = google_cloud_tasks_queue.datasets_worker_background.location
  name     = google_cloud_tasks_queue.datasets_worker_background.name
  role     = "roles/cloudtasks.viewer"
  member   = "serviceAccount:${module.apis_service.runtime_service_account_email}"
}

output "datasets_worker_background_queue_name" {
  description = "Full resource name of the background Cloud Tasks queue. dfo-apis's DFO_TASKS_BACKGROUND_QUEUE (main.tf) reads this."
  value       = google_cloud_tasks_queue.datasets_worker_background.id
}

output "datasets_worker_queue_name" {
  description = "Full resource name of the Cloud Tasks queue. dfo-apis's DFO_TASKS_QUEUE (main.tf) reads this."
  value       = google_cloud_tasks_queue.datasets_worker.id
}
