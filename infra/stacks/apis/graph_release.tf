# A job that reads the Data Commons Spanner database and, after a gate,
# publishes an immutable release of the platform tables and the DFO parts
# derived from them. It writes each release's parts and manifest create-only and
# moves one pointer last. The apis service and the datasets worker load the
# published release.

variable "graph_release_serving" {
  description = "Whether the apis service and datasets worker load the graph release (GRAPH_RELEASE_URI). They refuse to start when no release is published, so set it true only once the builder has published in this environment."
  type        = bool
  default     = false
}

locals {
  document_un_enabled = true
}

# These bindings must land before the first plan that reads the pointers.
# Listing the bucket is needed for exact-name checks. Only pointer contents are
# readable, never the Parquet tables or the documents.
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

# Checks the published inputs before either job starts preparing documents. The
# check on the current pair in the API revision protects the revision itself.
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

# A bucket of its own, because the Datasets working bucket expires objects after
# 30 days, which would delete the pointer in a quiet month, and so that the
# builder's write access reaches only its releases.
resource "google_storage_bucket" "graph_release" {
  name                        = "${var.namespace}-graph-release-${var.project_id}"
  project                     = var.project_id
  location                    = var.region
  uniform_bucket_level_access = true

  # No lifecycle_rule: the job prunes releases itself, and an age rule could
  # delete the manifest that the pointer names.
}

output "graph_release_bucket_name" {
  description = "Name of the graph release bucket. The job publishes parts and manifests and moves one pointer; dfo-apis's GRAPH_RELEASE_URI reads gs://<this>/."
  value       = google_storage_bucket.graph_release.name
}

resource "google_service_account" "graph_release_job" {
  project      = var.project_id
  account_id   = "${var.namespace}-graph-release-job"
  display_name = "Graph release build job"
}

# The job uses the Spanner client directly, so it needs no BigQuery,
# instance-level Spanner or Data Boost role.
resource "google_spanner_database_iam_member" "graph_release_job_spanner_reader" {
  # Unset outside use_dev_mixer: dev and prod state record no project, so
  # setting one would replace the grant.
  project  = var.use_dev_mixer ? local.datacommons_project_id : null
  instance = var.dc_spanner_instance_id
  database = var.dc_spanner_database_id
  role     = "roles/spanner.databaseReader"
  member   = google_service_account.graph_release_job.member
}

# The job stamps each release with the DC service's serving revision.
resource "google_cloud_run_v2_service_iam_member" "graph_release_job_dc_viewer" {
  project  = local.datacommons_project_id
  location = var.region
  name     = var.datacommons_service_name
  role     = "roles/run.viewer"
  member   = google_service_account.graph_release_job.member
}

resource "google_storage_bucket_iam_member" "graph_release_job_object_user" {
  bucket = google_storage_bucket.graph_release.name
  role   = "roles/storage.objectUser"
  member = google_service_account.graph_release_job.member
}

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

      # No retry: the next tick comes within 10 minutes, and the job's lease
      # already keeps two executions from building at once.
      max_retries = 0

      # Must equal the lease ttl in dfo-apis's graph_release.job. The lease has
      # no renewal and lapses after that long because Cloud Run has killed its
      # holder by then.
      timeout = "1800s"

      containers {
        image   = coalesce(var.graph_release_bootstrap_image, local.live_apis_image)
        command = ["python"]
        args    = ["-m", "dfo_data_tools.release.jobs.job"]

        # Every v2 setting and the principal group, identical to the API
        # service's.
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

        # Our mixer and its SDMX API, which the gate reads. The dev graph serves
        # reads anonymously, so DATASETS_GRAPH_TOKEN stays unset, as on the apis
        # service.
        env {
          name  = "DATASETS_GRAPH_BASE_URL"
          value = var.datasets_graph_base_url
        }

        env {
          name  = "DATASETS_SDMX_BASE_URL"
          value = var.datasets_sdmx_base_url
        }

        # The builder starts one search catalogue execution after each publish
        # whenever this is set. Without `graph_release_coverage` the execution
        # finds an unchanged build key and exits.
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

# For the call the builder makes after each publish.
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

# A gate finding and an unavailable dependency (the mixer, SDMX, the bucket or
# the Admin API) both exit 0, so these metrics are their alert, with the
# no-progress policy behind them after 6 hours. A failed start of the search
# catalogue job also exits 0 with the release published, and the catalogue then
# stays on the previous release until the next publish or deploy. The
# failed-execution condition covers an unclassified exception, a task timeout
# and an out-of-memory kill.
#
# After an unavailable build, ticks with the same inputs skip for 10 minutes and
# log the `graph_release_unavailable` line again as a backoff repeat. The first
# tick after that retries.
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

# Counts ticks blocked by a gate finding: `gate_failed` on the tick that finds
# it, `inputs_failed` on every later tick with the same inputs. The stale line
# misses that state when the serving release already has the newest import, as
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

# Counts one per execution, from the terminal heartbeat. The
# `graph_release_unavailable` line would overcount: a tick whose build and stale
# check both fail logs it twice, and backoff repeats and lease-blocked ticks log
# it without trying the dependency.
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

# A Scheduler that stops starting the job shows only as this line's absence. Two
# outcomes are left out, since counting either would keep the heartbeat present
# while no build completes: `error`, an unclassified exception, and
# `lease_held`, logged by every tick that a lease blocks, including the lease of
# a killed build. An absence condition arms only after its series has existed,
# so the failed-execution condition covers a builder that has never logged a
# heartbeat.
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

# The release still publishes with variables outside it in its own families
# (`blind_spots.shared` and `blind_spots.unread`), so this metric is that case's
# only alert.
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

# A serving process logs `graph_release_refused` once per release id, when it
# declines a release it cannot serve and keeps the one it has, and
# `graph_release_recheck_failed` about once a minute per instance while rechecks
# of the pointer fail or are skipped. Neither stops the service, so these
# metrics are their only alert.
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

# Cloud Monitoring can take a few minutes to know a new log-based metric, and a
# policy created before then fails with a 404 "Cannot find metric(s) that match
# type". `depends_on` orders only the two API calls, and condition_threshold has
# no `disable_metric_validation`.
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
  # A new metric replaces the sleep, so that its policies wait too. `depends_on`
  # alone leaves an existing sleep in place.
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

  # ALIGN_SUM, since Cloud Logging writes a zero sample in the interval beside
  # each non-zero one, which ALIGN_COUNT would count as an event. Every 600 s
  # tick logs the stale line while an import is stale, so a 720 s window keeps
  # one incident open throughout.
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

  # A blocked tick counts every 600 s, except while an ingestion or a rebuild
  # holds its lock. A new import that fails the gate again runs both in turn,
  # which can put 35 minutes between counted ticks. The 3600 s window adds two
  # ticks and 5 minutes, so that one incident stays open.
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

  # A threshold above 1 opens the alert on the second failed attempt. After a
  # build fails, ticks skip the same inputs for 600 s, so the retry starts 600
  # to 1200 s after the failure and logs its heartbeat before the 1800 s task
  # timeout: two failures are less than 3000 s apart. A failure before the build
  # records nothing, and the next tick retries.
  #
  # The 6300 s window spans two such gaps plus 300 s for start-up latency, so
  # one incident stays open until the dependency recovers. A window of one gap
  # would close and reopen it between slow failures. Two single failures, each
  # cleared by its retry, also open the alert when they land within 105 minutes
  # of each other. A backoff tick whose stale check cannot read counts too,
  # since that read failed.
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

  # In this policy and not the heartbeat one, whose 7-day auto-close would keep
  # the incident open for a week after the job recovers.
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

# A policy of its own, because the hour's auto-close above would close an
# absence incident while the heartbeat is missing. The longest healthy gap is
# 2400 s: a build of at most 1800 s, whose ticks log the uncounted `lease_held`,
# and one tick of 600 s. The window adds 300 s for start-up latency.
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
# slow build, an import or one retry clears well inside 6 hours. A longer gate
# finding or outage opens this incident beside its own, and so does a hold on a
# release older than the newest inputs. The incident repeats daily until
# auto-close ends it at 7 days, the API maximum.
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

# A refusal logs once per release id, so any occurrence opens an incident. A
# recheck failure repeats about once a minute per instance, so its condition
# waits 10 minutes, and a single failed read of the pointer does not open it.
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

# A swap has the serving release and the incoming one in memory together, so the
# next swap can kill an instance near its limit. The p99 of per-instance
# fractions catches one instance running hot.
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

# A notice: the release published and serves. A policy of its own, so that its
# documentation reaches the operator alone.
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
