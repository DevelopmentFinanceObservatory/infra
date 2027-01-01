# The graph release: a job that reads the Data Commons Spanner database and
# publishes an immutable release of the platform tables and the DFO parts
# derived from them, after a gate. The apis service and the datasets worker
# load the published release. The job writes each release's parts and
# manifest create-only and moves one pointer last. It reuses variables.tf's
# Spanner ids and main.tf's google_project_service.cloudscheduler, follows
# origin_catalogue.tf's alerting conventions, and has its own identities and
# bucket.

variable "graph_release_serving" {
  description = "Whether the apis service and datasets worker load the graph release (GRAPH_RELEASE_URI). They refuse to start when no release is published, so set it true only once the builder has published in this environment."
  type        = bool
  default     = false
}

locals {
  document_un_enabled = true
}

# These bindings must land before the first plan that reads the pointers.
# Bucket listing is needed for exact-name checks. Only pointer contents
# are readable, never the Parquet tables or the documents themselves.
resource "google_storage_bucket_iam_member" "graph_preflight_planner" {
  for_each = {
    release   = google_storage_bucket.graph_release.name
    catalogue = google_storage_bucket.origin_catalogue.name
  }
  bucket = each.value
  member = "serviceAccount:dfo-infra-planner@${var.project_id}.iam.gserviceaccount.com"
  role   = "roles/storage.objectViewer"
  condition {
    title = "list_and_read_publication_pointers"
    expression = join(" || ", [
      "resource.type == 'storage.googleapis.com/Bucket'",
      "(resource.name.startsWith('projects/_/buckets/${each.value}/objects/format-') && resource.name.endsWith('/current.json'))",
      "resource.name.startsWith('projects/_/buckets/${each.value}/objects/graph-documents-v1/refs/')",
    ])
  }
}

# Verify the published inputs before either job starts preparing documents.
# The additional check on the current pair protects the API revision itself.
module "graph_document_check" {
  source            = "../../modules/graph-document-check"
  count             = var.graph_publish_documents ? 1 : 0
  release_bucket    = google_storage_bucket.graph_release.name
  catalogue_bucket  = google_storage_bucket.origin_catalogue.name
  warm_before_ready = var.warm_before_ready
  formats           = var.graph_reader_formats
  activation_only   = true
  publisher_variant = local.document_un_enabled ? "un" : "base"
}

variable "graph_release_withhold_datasets" {
  description = "Opt-in datasets the graph release builder leaves out of the release (GRAPH_RELEASE_WITHHOLD_DATASETS), each by its dfo-apis declared id or label, until this environment's Data Commons imports them. dfo-apis refuses a dataset that is not opt-in. Empty builds every declared dataset."
  type        = list(string)
  default     = []
}

variable "graph_release_coverage" {
  description = "Whether the apis service, the datasets worker and the search catalogue job serve the code index and coverage from the graph release (GRAPH_RELEASE_COVERAGE=1). Requires graph_release_serving. The release must already carry its serving views, which the builder publishes whenever it runs."
  type        = bool
  default     = false

  validation {
    condition     = !var.graph_release_coverage || var.graph_release_serving
    error_message = "graph_release_coverage reads the release that graph_release_serving mounts, so it requires graph_release_serving."
  }
}

variable "graph_release_origin" {
  description = "Whether the apis service, the datasets worker and the search catalogue job read the origin catalogue from the graph release (GRAPH_RELEASE_ORIGIN=1) in place of the origin catalogue artifact. Requires graph_release_coverage, since dfo-apis refuses GRAPH_RELEASE_ORIGIN without GRAPH_RELEASE_COVERAGE at startup."
  type        = bool
  default     = false

  validation {
    condition     = !var.graph_release_origin || var.graph_release_coverage
    error_message = "graph_release_origin reads the release that graph_release_coverage binds, so it requires graph_release_coverage."
  }
}

variable "graph_release_schedule" {
  description = "Cron schedule of the Cloud Scheduler tick that starts the graph release builder. The alert windows in this file are sized for a 10-minute tick. If you change the interval, revisit the unavailable condition's alignment period and the heartbeat absence window."
  type        = string
  default     = "*/10 * * * *"
}

variable "graph_release_enabled" {
  description = "Whether the graph release builder runs. False (the default) creates the Scheduler trigger paused and the alert policies disabled, so the stack applies before the dfo-apis image that carries graph_release.job is deployed. Set true once that image is live."
  type        = bool
  default     = false
}

# ─────────────────────────────────────────────────────────────────────────────
# Bucket
# ─────────────────────────────────────────────────────────────────────────────

# A dedicated bucket: the Datasets working bucket expires objects after 30
# days, which would delete the pointer in a quiet month, and GCS has no
# prefix-scoped IAM. It is separate from the origin catalogue bucket, so the
# builder's write access reaches only its own releases.
resource "google_storage_bucket" "graph_release" {
  name                        = "${var.namespace}-graph-release-${var.project_id}"
  project                     = var.project_id
  location                    = var.region
  uniform_bucket_level_access = true

  # No lifecycle_rule: the job prunes releases itself, and the pointer names
  # a manifest a bucket-level age rule could delete.
}

output "graph_release_bucket_name" {
  description = "Name of the graph release bucket. The job publishes parts and manifests and moves one pointer; dfo-apis's GRAPH_RELEASE_URI reads gs://<this>/."
  value       = google_storage_bucket.graph_release.name
}

# ─────────────────────────────────────────────────────────────────────────────
# Job identity and its Spanner, Cloud Run and storage access
# ─────────────────────────────────────────────────────────────────────────────

# Its own identity, so the grants below reach the builder alone.
resource "google_service_account" "graph_release_job" {
  project      = var.project_id
  account_id   = "${var.namespace}-graph-release-job"
  display_name = "Graph release build job"
}

# The job reads the Data Commons database directly with the Spanner client,
# which needs the database reader role. It reads through no BigQuery
# connection, so it holds no BigQuery role, no instance-level Spanner role
# and no Data Boost role.
resource "google_spanner_database_iam_member" "graph_release_job_spanner_reader" {
  # Unset outside use_dev_mixer: the provider default matches, and dev and
  # prod state records no project, so setting one would replace the grant.
  project  = var.use_dev_mixer ? local.datacommons_project_id : null
  instance = var.dc_spanner_instance_id
  database = var.dc_spanner_database_id
  role     = "roles/spanner.databaseReader"
  member   = google_service_account.graph_release_job.member
}

# The job reads the DC service's serving revision through the Cloud Run Admin
# API, as graph_generation_access.tf grants the serving identities, and
# stamps each release with it.
resource "google_cloud_run_v2_service_iam_member" "graph_release_job_dc_viewer" {
  project  = local.datacommons_project_id
  location = var.region
  name     = var.datacommons_service_name
  role     = "roles/run.viewer"
  member   = google_service_account.graph_release_job.member
}

# The job creates parts and manifests, moves the pointer, takes and releases
# a create-only lease, and prunes old releases, so it needs create, get, list
# and delete: roles/storage.objectUser.
resource "google_storage_bucket_iam_member" "graph_release_job_object_user" {
  bucket = google_storage_bucket.graph_release.name
  role   = "roles/storage.objectUser"
  member = google_service_account.graph_release_job.member
}

# Read-only for the serving identities, which load the release.
resource "google_storage_bucket_iam_member" "graph_release_apis_runtime_viewer" {
  bucket = google_storage_bucket.graph_release.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${module.apis_service.runtime_service_account_email}"
}

resource "google_storage_bucket_iam_member" "graph_release_datasets_worker_viewer" {
  bucket = google_storage_bucket.graph_release.name
  role   = "roles/storage.objectViewer"
  member = google_service_account.datasets_worker.member
}

# The search catalogue job loads the release it builds the catalogue from,
# once var.graph_release_coverage is true.
resource "google_storage_bucket_iam_member" "graph_release_search_catalogue_viewer" {
  count = var.graph_release_coverage ? 1 : 0

  bucket = google_storage_bucket.graph_release.name
  role   = "roles/storage.objectViewer"
  member = google_service_account.search_catalogue_job.member
}

resource "google_service_account_iam_member" "graph_release_job_deployer_act_as" {
  service_account_id = google_service_account.graph_release_job.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${data.google_service_account.apis_deployer.email}"
}

# ─────────────────────────────────────────────────────────────────────────────
# Job
# ─────────────────────────────────────────────────────────────────────────────

variable "graph_reader_formats" {
  description = "Release and catalogue pointer versions for the deployed API. The candidate image verifies both on deploy when publishing documents."
  type        = object({ release = number, catalogue = number })
}

variable "graph_release_bootstrap_image" {
  description = "Overrides the image the graph release Job is created with. The deploy pipeline replaces it per execution; null (the default) bootstraps from local.live_apis_image, the tag the apis service is currently running."
  type        = string
  default     = null
}

resource "google_cloud_run_v2_job" "graph_release" {
  name     = "${var.namespace}-graph-release"
  location = var.region
  project  = var.project_id

  deletion_protection = var.stateless_deletion_protection

  template {
    template {
      service_account = google_service_account.graph_release_job.email

      # No retry. The Scheduler polls every 10 minutes and the job's lease
      # keeps overlapping executions from both building, so a retry only
      # delays the poll that would have started the next attempt.
      max_retries = 0

      # Equal to the lease ttl in dfo-apis's graph_release.job. A lease
      # lapses after that long because Cloud Run has killed the run holding
      # it by then, and the job has no renewal, so the two values move
      # together.
      timeout = "1800s"

      containers {
        image   = coalesce(var.graph_release_bootstrap_image, local.live_apis_image)
        command = ["python"]
        args    = ["-m", "dfo_data_tools.release.jobs.job"]

        # Every v2 setting and the principal group, identical to the API service's.
        dynamic "env" {
          for_each = local.v2_container_env
          content {
            name  = env.key
            value = env.value
          }
        }
        dynamic "env" {
          for_each = var.graph_publish_documents ? {
            ORIGIN_CATALOGUE_UN_SYSTEM_ENABLED = tostring(local.document_un_enabled)
            DFO_PUBLISH_DOCUMENTS              = "true"
            DFO_GRAPH_READER_FORMATS           = jsonencode(var.graph_reader_formats)
            UN_GRAPH_BASE_URL                  = var.un_graph_base_url
            GRAPH_DCP_BASE_URL                 = var.graph_dcp_base_url
            ORIGIN_CATALOGUE_URI               = "gs://${google_storage_bucket.origin_catalogue.name}/"
          } : {}
          content {
            name  = env.key
            value = env.value
          }
        }

        resources {
          limits = {
            cpu    = "2"
            memory = "8Gi"
          }
        }

        env {
          name  = "GRAPH_RELEASE_URI"
          value = "gs://${google_storage_bucket.graph_release.name}/"
        }

        env {
          name  = "GRAPH_RELEASE_SPANNER_PROJECT"
          value = local.datacommons_project_id
        }

        env {
          name  = "GRAPH_RELEASE_SPANNER_INSTANCE"
          value = var.dc_spanner_instance_id
        }

        env {
          name  = "GRAPH_RELEASE_SPANNER_DATABASE"
          value = var.dc_spanner_database_id
        }

        env {
          name  = "DATACOMMONS_SERVICE_NAME"
          value = local.datacommons_service_resource
        }

        # Our mixer and its SDMX API, which the gate reads. The dev graph
        # serves reads anonymously, so DATASETS_GRAPH_TOKEN stays unset, as on
        # the apis service.
        env {
          name  = "DATASETS_GRAPH_BASE_URL"
          value = var.datasets_graph_base_url
        }

        env {
          name  = "DATASETS_SDMX_BASE_URL"
          value = var.datasets_sdmx_base_url
        }

        # The builder starts one search catalogue execution after each
        # publish, through the Cloud Run Admin API. It does so whenever the
        # variable is set, whatever graph_release_coverage says: without the
        # flag the execution finds an unchanged build key and exits.
        env {
          name  = "SEARCH_CATALOGUE_JOB_NAME"
          value = "projects/${var.project_id}/locations/${var.region}/jobs/${google_cloud_run_v2_job.search_catalogue.name}"
        }

        env {
          name  = "GRAPH_RELEASE_WITHHOLD_DATASETS"
          value = join(",", var.graph_release_withhold_datasets)
        }

        env {
          name  = "SPANNER_DISABLE_BUILTIN_METRICS"
          value = "true"
        }
      }

      # The same private path the service and the migrate Job use; the mixer
      # sits on a public address, reached over the default route.
      vpc_access {
        network_interfaces {
          network    = module.psc_network.network_id
          subnetwork = module.psc_network.subnetwork_id
        }
        egress = "PRIVATE_RANGES_ONLY"
      }
    }
  }

  lifecycle {
    ignore_changes = [
      template[0].template[0].containers[0].image,
      # deploy.yml owns the entry module; these args are the create-time value.
      template[0].template[0].containers[0].args,
      client,
      client_version,
    ]
  }

  depends_on = [
    google_spanner_database_iam_member.graph_release_job_spanner_reader,
    google_storage_bucket_iam_member.graph_release_job_object_user,
    google_storage_bucket_iam_member.graph_documents_catalogue_reader,
    module.graph_document_check,
  ]
}

resource "google_cloud_run_v2_job_iam_member" "graph_release_deployer_run_developer" {
  project  = google_cloud_run_v2_job.graph_release.project
  location = google_cloud_run_v2_job.graph_release.location
  name     = google_cloud_run_v2_job.graph_release.name
  role     = "roles/run.developer"
  member   = "serviceAccount:${data.google_service_account.apis_deployer.email}"
}

# run.jobs.run against the search catalogue job alone, for the call the
# builder makes after each publish.
resource "google_cloud_run_v2_job_iam_member" "graph_release_job_catalogue_invoker" {
  project  = google_cloud_run_v2_job.search_catalogue.project
  location = google_cloud_run_v2_job.search_catalogue.location
  name     = google_cloud_run_v2_job.search_catalogue.name
  role     = "roles/run.invoker"
  member   = google_service_account.graph_release_job.member
}

output "graph_release_job_name" {
  description = "Name of the graph release Job. The deploy workflow runs `gcloud run jobs update --image` against it before it deploys the datasets worker and the apis service."
  value       = google_cloud_run_v2_job.graph_release.name
}

# ─────────────────────────────────────────────────────────────────────────────
# Scheduler
# ─────────────────────────────────────────────────────────────────────────────

resource "google_service_account" "graph_release_scheduler" {
  project      = var.project_id
  account_id   = "${var.namespace}-graph-rel-scheduler"
  display_name = "Graph release job Cloud Scheduler trigger"
}

resource "google_cloud_run_v2_job_iam_member" "graph_release_scheduler_invoker" {
  project  = google_cloud_run_v2_job.graph_release.project
  location = google_cloud_run_v2_job.graph_release.location
  name     = google_cloud_run_v2_job.graph_release.name
  role     = "roles/run.invoker"
  member   = google_service_account.graph_release_scheduler.member
}

resource "google_cloud_scheduler_job" "graph_release" {
  name      = "${var.namespace}-graph-release-tick"
  project   = var.project_id
  region    = var.region
  schedule  = var.graph_release_schedule
  time_zone = "Etc/UTC"
  paused    = !var.graph_release_enabled

  http_target {
    http_method = "POST"
    uri         = "https://${var.region}-run.googleapis.com/apis/run.googleapis.com/v1/namespaces/${var.project_id}/jobs/${google_cloud_run_v2_job.graph_release.name}:run"

    oauth_token {
      service_account_email = google_service_account.graph_release_scheduler.email
      scope                 = "https://www.googleapis.com/auth/cloud-platform"
    }
  }

  depends_on = [
    google_project_service.cloudscheduler,
    google_cloud_run_v2_job_iam_member.graph_release_scheduler_invoker,
  ]
}

# ─────────────────────────────────────────────────────────────────────────────
# Alerting: a stale import, a failed gate, a dependency down, a catalogue trigger that failed, a failed execution, or no tick completing
# ─────────────────────────────────────────────────────────────────────────────

# dfo-apis's graph_release.job logs `graph_release_stale` while the newest
# import has waited over 30 minutes without a release, `graph_release_gate_failed`
# when the gate finds a deterministic fault and keeps the previous release
# serving, and `graph_release_unavailable` when a dependency (the mixer,
# SDMX, the bucket or the Admin API) could not answer. A gate finding and an
# unavailable dependency both exit 0, so these log metrics are their
# alert, with the no-progress policy behind them after 6 hours. `graph_release_catalogue_trigger_failed` is logged at WARNING when
# the call that starts the search catalogue job after a publish fails. The
# job still reports the release as published and exits 0, so this metric is
# the only alert, and the catalogue stays on the previous release until the
# next publish or deploy starts the job. The job exits non-zero for an exception it does not classify, a task
# timeout or an out-of-memory kill, and the failed-execution condition below
# covers those. Ticks in the 10 minutes after an unavailable build with the
# same inputs skip without rebuilding, exit 0 and log the recorded
# `graph_release_unavailable` line again, marked as a backoff repeat. The
# 10-minute tick interval equals that backoff, so the next tick either repeats
# the line or retries, and the first tick after the backoff retries.
resource "google_logging_metric" "graph_release_stale" {
  name    = "${var.namespace}-graph-release-stale"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.graph_release.name}"
    resource.labels.location="${var.region}"
    jsonPayload.event="graph_release_stale"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# Counts ticks blocked by a gate finding, from the terminal heartbeat. The tick
# that finds the fault ends `gate_failed`, and every later tick with the same
# inputs skips the build and ends `inputs_failed`. The stale line does not
# cover that state when the serving release already holds the newest import, as
# after a Data Commons revision or image change alone.
resource "google_logging_metric" "graph_release_gate_failed" {
  name    = "${var.namespace}-graph-release-gate-failed"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.graph_release.name}"
    resource.labels.location="${var.region}"
    jsonPayload.event="graph_release_heartbeat"
    jsonPayload.outcome=("gate_failed" OR "inputs_failed")
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# Counts ticks that left the pointer on a release built from the newest inputs.
# Its absence catches every state that exits 0 without progress, including a
# held pointer and an import row that never completes, which log no stale line.
resource "google_logging_metric" "graph_release_healthy" {
  name    = "${var.namespace}-graph-release-healthy"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.graph_release.name}"
    resource.labels.location="${var.region}"
    jsonPayload.event="graph_release_heartbeat"
    jsonPayload.outcome=("inputs_built" OR "published" OR "release_unchanged")
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

resource "google_logging_metric" "graph_release_catalogue_trigger_failed" {
  name    = "${var.namespace}-graph-release-catalogue-trigger-failed"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.graph_release.name}"
    resource.labels.location="${var.region}"
    jsonPayload.event="graph_release_catalogue_trigger_failed"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# Counts executions that ended unavailable, one per execution, from the
# terminal heartbeat. The `graph_release_unavailable` line would overcount: a
# tick whose build and stale check both fail logs it twice, and backoff
# repeats and lease-blocked ticks log it again without trying the dependency.
# Those repeats end with outcome `unavailable_backoff` or `lease_held`, which
# this filter leaves out.
resource "google_logging_metric" "graph_release_unavailable" {
  name    = "${var.namespace}-graph-release-unavailable"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.graph_release.name}"
    resource.labels.location="${var.region}"
    jsonPayload.event="graph_release_heartbeat"
    jsonPayload.outcome="unavailable"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# Every tick logs `graph_release_heartbeat`. A Scheduler that stops starting
# the job produces no stale line and no failed execution. Only the heartbeat's
# absence shows it. The metric counts every tick that exits by a path the job
# classifies: published, skipped, gate failed or dependency unavailable. It
# leaves out two outcomes. A tick that raises an exception it does not
# classify logs `error` and no stale, gate or unavailable line. A build killed
# by the task timeout or out of memory logs nothing and leaves its lease, and
# every tick the lease blocks logs `lease_held`. Counting either would keep
# the heartbeat present while no build completes. The absence alert below
# covers a Scheduler that stopped and a build killed on every run. An absence
# condition arms only after its series has existed, so a builder that has
# never logged a heartbeat is covered by the failed-execution condition on
# the stale policy, which needs no earlier sample.
resource "google_logging_metric" "graph_release_heartbeat" {
  name    = "${var.namespace}-graph-release-heartbeat"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.graph_release.name}"
    resource.labels.location="${var.region}"
    jsonPayload.event="graph_release_heartbeat"
    NOT jsonPayload.outcome="error"
    NOT jsonPayload.outcome="lease_held"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# `graph_release_published` carries `blind_spots.shared` and
# `blind_spots.unread`, counts of variables outside the release in its own
# families. The release still publishes with a nonzero count, so this metric
# counts the publishes that carry one and is that case's only alert.
resource "google_logging_metric" "graph_release_blind_spots" {
  name    = "${var.namespace}-graph-release-blind-spots"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.graph_release.name}"
    resource.labels.location="${var.region}"
    jsonPayload.event="graph_release_published"
    (jsonPayload.blind_spots.shared>0 OR jsonPayload.blind_spots.unread>0)
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# The apis service and the datasets worker load the release in process. Each
# logs `graph_release_refused` at ERROR, once per release id, when it declines
# a release it cannot serve and keeps the one it holds, and
# `graph_release_recheck_failed` at WARNING on every recheck of the pointer
# that fails or is skipped, about once a minute per instance while it fails.
# Neither stops the service, so these log metrics are their only alert.
locals {
  graph_release_serving_services = [
    module.apis_service.service_name,
    local.datasets_worker_service_name,
  ]
  graph_release_serving_filter = <<-EOT
    resource.type="cloud_run_revision"
    resource.labels.service_name=(${join(" OR ", [for name in local.graph_release_serving_services : "\"${name}\""])})
    resource.labels.location="${var.region}"
  EOT
}

resource "google_logging_metric" "graph_release_refused" {
  name    = "${var.namespace}-graph-release-refused"
  project = var.project_id
  filter  = <<-EOT
    ${local.graph_release_serving_filter}
    jsonPayload.event="graph_release_refused"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

resource "google_logging_metric" "graph_release_recheck_failed" {
  name    = "${var.namespace}-graph-release-recheck-failed"
  project = var.project_id
  filter  = <<-EOT
    ${local.graph_release_serving_filter}
    jsonPayload.event="graph_release_recheck_failed"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# Waits out the log-based metrics' propagation to Cloud Monitoring before
# the alert policies name them. The Terraform google provider's create call
# for google_logging_metric returns as soon as the API accepts the metric
# definition, but Cloud Monitoring's own descriptor for a brand-new log-based
# metric can take up to a few minutes to propagate to the alerting backend;
# creating an alert policy immediately afterward risks a 404 "Cannot find
# metric(s) that match type" that a plain depends_on can't close, since that
# only orders the two API calls, not the metric's propagation between them.
# condition_threshold has no disable_metric_validation escape hatch (that
# argument exists only on condition_prometheus_query_language in the current
# provider), so this waits out the propagation window explicitly instead.
resource "time_sleep" "graph_release_metric_propagation" {
  depends_on = [
    google_logging_metric.graph_release_stale,
    google_logging_metric.graph_release_gate_failed,
    google_logging_metric.graph_release_unavailable,
    google_logging_metric.graph_release_catalogue_trigger_failed,
    google_logging_metric.graph_release_heartbeat,
    google_logging_metric.graph_release_refused,
    google_logging_metric.graph_release_recheck_failed,
    google_logging_metric.graph_release_blind_spots,
  ]
  # A new metric replaces the sleep, so the policies wait for it as they did
  # for the first ones. depends_on alone leaves an existing sleep in place.
  triggers = {
    metrics = join(",", [
      google_logging_metric.graph_release_stale.name,
      google_logging_metric.graph_release_gate_failed.name,
      google_logging_metric.graph_release_unavailable.name,
      google_logging_metric.graph_release_catalogue_trigger_failed.name,
      google_logging_metric.graph_release_heartbeat.name,
      google_logging_metric.graph_release_healthy.name,
      google_logging_metric.graph_release_refused.name,
      google_logging_metric.graph_release_recheck_failed.name,
      google_logging_metric.graph_release_blind_spots.name,
    ])
  }
  create_duration = "120s"
}

resource "google_monitoring_alert_policy" "graph_release_stale" {
  project      = var.project_id
  display_name = "Graph release stale, gate failed, dependency unavailable, catalogue trigger failed or execution failed"
  combiner     = "OR"
  enabled      = var.graph_release_enabled

  depends_on = [time_sleep.graph_release_metric_propagation]

  # ALIGN_SUM, since Cloud Logging writes a zero sample in the interval
  # beside each non-zero one, which ALIGN_COUNT would count as an event.
  # Every tick logs the stale line while an import is stale, and ticks come
  # every 600 s. A 720 s window (one tick plus 120 s of margin) always holds
  # the last tick's line, so the condition stays true, and one incident stays
  # open, for as long as the import is stale.
  conditions {
    display_name = "graph_release_stale logged"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.graph_release_stale.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "720s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  # A blocked tick counts every 600 s, except while an ingestion holds its lock
  # or a rebuild holds the lease. A new import that fails the gate again runs
  # both in turn, and 35 minutes has passed between counted ticks that way. A
  # 3600 s window adds two ticks and 5 minutes to that, so a fault that outlasts
  # a rebuild keeps one incident open. The incident closes an hour after the
  # last blocked tick.
  conditions {
    display_name = "graph release blocked by a gate finding"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.graph_release_gate_failed.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "3600s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  # Each execution logs one terminal heartbeat, and the metric counts those
  # with outcome `unavailable`: a dependency failed during the build, before
  # it, or in the stale check. A build that fails logs it b seconds after its
  # tick and records its inputs. Ticks within the next 600 s skip those inputs
  # and end `unavailable_backoff`, ticks that find a retry still holding the
  # lease end `lease_held`, and neither counts. The retry runs on the first
  # tick 600 s or more after the failure. Ticks come every 600 s, so it starts 600 to 1200 s after the
  # first heartbeat, and a retry that fails b' seconds later logs the second
  # count 600 + b' to 1200 + b' seconds after the first. A failed retry logs
  # its heartbeat before the 1800 s task timeout, so the gap stays under
  # 3000 s. A failure before the build records nothing, so the next tick, 600 s
  # later, retries at once.
  #
  # ALIGN_SUM over a 6300 s window counts the executions, and a threshold
  # above 1 with no duration opens the alert on the second failed attempt:
  # about 20 minutes after the first tick for a quick build failure, 10
  # minutes for a failure before the build. The window spans two retry gaps
  # (2 x 3000 s) plus 300 s for Scheduler and start-up latency, so during an
  # outage it always holds the latest failure and the one before it, and one
  # incident stays open until the dependency recovers. A window of one gap
  # would drop to one count between slow failures (a build failing after 29
  # minutes fails again 40 minutes later) and close and reopen the incident.
  # The incident closes about 105 minutes after the last failure. Two single
  # failures, each cleared by its retry, also open the alert when they land
  # within 105 minutes of each other.
  # A backoff tick whose own stale check cannot read ends `unavailable` and
  # counts, since that read failed.
  conditions {
    display_name = "graph release ended unavailable twice in 105 minutes"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.graph_release_unavailable.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 1
      duration        = "0s"

      aggregations {
        alignment_period   = "6300s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  conditions {
    display_name = "graph_release_catalogue_trigger_failed logged"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.graph_release_catalogue_trigger_failed.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "120s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  # The job exits non-zero only for an unclassified exception, a task timeout
  # or an out-of-memory kill. It sits in this policy, not the heartbeat one,
  # because a failed execution is a discrete event and the 7-day auto-close
  # there would keep its incident open for a week after the job recovers. It
  # needs no duration, so the 120s window opens the incident on the first
  # failure whatever the tick interval.
  conditions {
    display_name = "graph release Job execution failed"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND resource.labels.job_name=\"${google_cloud_run_v2_job.graph_release.name}\" AND resource.labels.location=\"${var.region}\" AND metric.type=\"run.googleapis.com/job/completed_execution_count\" AND metric.labels.result=\"failed\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "120s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "3600s"

    dynamic "notification_channel_strategy" {
      for_each = local.alert_notification_channels

      content {
        notification_channel_names = [notification_channel_strategy.value]
        renotify_interval          = local.alert_renotify_interval
      }
    }
  }
}

# Its own policy, so its incident closes on its own timer. The conditions
# above auto-close after an hour, which would close an absence incident
# while the heartbeat is missing. A healthy build logs its own heartbeat when
# it finishes, at most 1800 s (the task timeout) after its tick. The ticks
# during that build log `lease_held`, which is not counted, so the next
# heartbeat comes from the first tick after the build ends, at most 600 s
# (one tick) later. The longest healthy gap is 1800 + 600 = 2400 s. The window
# is 2700 s, which adds 300 s of margin for tick and start-up latency. A build
# killed at the timeout logs none, so the alert opens once the window passes.
resource "google_monitoring_alert_policy" "graph_release_heartbeat" {
  project      = var.project_id
  display_name = "Graph release job not running"
  combiner     = "OR"
  enabled      = var.graph_release_enabled

  depends_on = [time_sleep.graph_release_metric_propagation]

  conditions {
    display_name = "no graph_release_heartbeat for 2700s"

    condition_absent {
      filter   = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.graph_release_heartbeat.name}\""
      duration = "2700s"

      aggregations {
        alignment_period   = "120s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "604800s"

    dynamic "notification_channel_strategy" {
      for_each = local.alert_notification_channels

      content {
        notification_channel_names = [notification_channel_strategy.value]
        renotify_interval          = local.alert_renotify_interval
      }
    }
  }
}

# The backstop for a job that ticks without progress, whatever the reason. A
# slow build, an import or one retry clears well inside 6 hours. A gate
# finding or an outage that lasts past 6 hours opens this incident beside its
# own. A hold on a release older than the newest inputs opens it too. The
# incident repeats daily until auto-close ends it at 7 days, the API maximum.
resource "google_monitoring_alert_policy" "graph_release_no_progress" {
  project      = var.project_id
  display_name = "Graph release not up to date for 6 hours"
  combiner     = "OR"
  enabled      = var.graph_release_enabled

  depends_on = [time_sleep.graph_release_metric_propagation]

  conditions {
    display_name = "no healthy graph_release_heartbeat for 21600s"

    condition_absent {
      filter   = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.graph_release_healthy.name}\""
      duration = "21600s"

      aggregations {
        alignment_period   = "120s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  documentation {
    mime_type = "text/markdown"
    content   = "No tick of the graph release job has ended `inputs_built`, `published` or `release_unchanged` for 6 hours, so serving may be on an older release. Read `outcome` on the job's latest `graph_release_heartbeat` lines. `held`: an operator's hold. `gate_failed` or `inputs_failed`: a gate finding, detailed on the `graph_release_gate_failed` line. `unavailable` or `unavailable_backoff`: a dependency could not answer. `import_not_successful` or `ingestion_lock_held`: a Data Commons import that failed, never finished or still holds its lock. `serving_revision_before_import`: the Data Commons service has no revision newer than the import. `lease_held` or no line: builds that never finish. `deploy/graph-release.md` in dfo-apis describes the gate and the hold commands."
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "604800s"

    dynamic "notification_channel_strategy" {
      for_each = local.alert_notification_channels

      content {
        notification_channel_names = [notification_channel_strategy.value]
        renotify_interval          = local.alert_renotify_interval
      }
    }
  }
}

# One policy for the two serving events. A refusal is a discrete event that
# logs once per release id, so any occurrence opens an incident. A recheck
# failure is logged about once a minute per instance while it lasts, so the
# condition needs it present in every 2-minute window for 10 minutes before it
# opens; a single failed read of the pointer does not. Each revision of the
# apis service and the worker is its own series, so either service tripping
# either condition opens the incident.
resource "google_monitoring_alert_policy" "graph_release_serving" {
  project      = var.project_id
  display_name = "Graph release refused or pointer recheck failing on the apis service or datasets worker"
  combiner     = "OR"
  enabled      = var.graph_release_enabled

  depends_on = [time_sleep.graph_release_metric_propagation]

  conditions {
    display_name = "graph_release_refused logged"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.graph_release_refused.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "120s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  conditions {
    display_name = "graph_release_recheck_failed logged for 10 minutes"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.graph_release_recheck_failed.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "600s"

      aggregations {
        alignment_period   = "120s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "3600s"

    dynamic "notification_channel_strategy" {
      for_each = local.alert_notification_channels

      content {
        notification_channel_names = [notification_channel_strategy.value]
        renotify_interval          = local.alert_renotify_interval
      }
    }
  }
}

# A swap holds the serving release and the incoming one in memory together, so
# an instance near its limit is an instance the next swap can kill. Cloud Run
# reports memory utilisation as a distribution of per-instance fractions; the
# p99 over 5 minutes above 0.8 catches one instance running hot. The policy
# names both services, since the same release loads in each.
resource "google_monitoring_alert_policy" "graph_release_memory" {
  project      = var.project_id
  display_name = "Apis service or datasets worker memory above 80%"
  combiner     = "OR"
  enabled      = var.graph_release_enabled

  dynamic "conditions" {
    for_each = local.graph_release_serving_services

    content {
      display_name = "${conditions.value} memory p99 above 80%"

      condition_threshold {
        filter          = "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${conditions.value}\" AND metric.type=\"run.googleapis.com/container/memory/utilizations\""
        comparison      = "COMPARISON_GT"
        threshold_value = 0.8
        duration        = "0s"

        aggregations {
          alignment_period   = "300s"
          per_series_aligner = "ALIGN_PERCENTILE_99"
        }
      }
    }
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "3600s"
  }
}

# A notice, not a fault: the release published and serves. Its own policy, so
# the documentation below reaches the operator alone and its incident closes
# on its own timer.
resource "google_monitoring_alert_policy" "graph_release_blind_spots" {
  project      = var.project_id
  display_name = "Graph release published with blind spots"
  combiner     = "OR"
  enabled      = var.graph_release_enabled

  depends_on = [time_sleep.graph_release_metric_propagation]

  conditions {
    display_name = "graph_release_published with blind spots logged"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.graph_release_blind_spots.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "120s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  documentation {
    mime_type = "text/markdown"
    content   = "A release published with variables outside it in its own families: serving may miss members if the origin catalogue does not list them. See what deploy/graph-release.md in dfo-apis says about blind spots."
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "3600s"
  }
}

resource "google_storage_bucket_iam_member" "graph_documents_catalogue_reader" {
  count  = var.graph_publish_documents ? 1 : 0
  bucket = google_storage_bucket.origin_catalogue.name
  role   = "roles/storage.objectViewer"
  member = google_service_account.graph_release_job.member
}
