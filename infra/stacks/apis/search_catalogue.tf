# A job that runs example sentences through the search engine, keeps the ones
# that answer with data, and publishes the result for GET /api/search/catalogue.
# It publishes as origin_catalogue.tf describes. Its build key is the origin
# catalogue build, the graph release id (while `graph_release_coverage` is
# true), the image's commit and the examples file, and it exits in seconds when
# none has changed. The graph release builder starts it after each publish, the
# deploy pipeline after each deploy, and a 15-minute tick while
# `search_catalogue_tick` is true.

variable "search_catalogue_tick" {
  description = "Whether a Cloud Scheduler tick starts the search catalogue job every 15 minutes, with its trigger identity and the heartbeat alert that fires when no run completes for an hour. False leaves the job to the graph release builder, which starts it after each publish, and the deploy pipeline. It needs a dfo-apis image whose job waits out a held lease, so a start that meets a running build is not lost, and the builder running (graph_release_enabled). Prod can turn it off once it serves from the graph release."
  type        = bool
  default     = true

  validation {
    condition     = var.use_dev_mixer ? !var.search_catalogue_tick : (var.search_catalogue_tick || var.graph_release_enabled)
    error_message = "Disable search_catalogue_tick during the v2 replay. Other deployments require either the tick or graph_release_enabled."
  }
}

# A bucket of its own, for the reasons in origin_catalogue.tf.
resource "google_storage_bucket" "search_catalogue" {
  name                        = "${var.namespace}-search-catalogue-${var.project_id}"
  project                     = var.project_id
  location                    = var.region
  uniform_bucket_level_access = true

  # No lifecycle_rule: the job prunes old builds itself, and an age rule could
  # delete the build that the pointer names.
}

output "search_catalogue_bucket_name" {
  description = "Name of the search catalogue artifact bucket. The job publishes under \"format-<n>/versions/<build id>/\" plus a \"format-<n>/current.json\" pointer; dfo-apis's SEARCH_CATALOGUE_URI reads gs://<this>/."
  value       = google_storage_bucket.search_catalogue.name
}

# The engine reads the graph and Gemini over public APIs with no Google
# credential, and entities from the resolvekit cache in the image, so the job
# needs no BigQuery, Spanner or Cloud Run grant.
resource "google_service_account" "search_catalogue_job" {
  project      = var.project_id
  account_id   = "${var.namespace}-search-catalogue-job"
  display_name = "Search catalogue build job"
}

resource "google_storage_bucket_iam_member" "search_catalogue_job_object_user" {
  bucket = google_storage_bucket.search_catalogue.name
  role   = "roles/storage.objectUser"
  member = google_service_account.search_catalogue_job.member
}

resource "google_storage_bucket_iam_member" "search_catalogue_job_origin_catalogue_viewer" {
  bucket = google_storage_bucket.origin_catalogue.name
  role   = "roles/storage.objectViewer"
  member = google_service_account.search_catalogue_job.member
}

# Separate from the service's key, so that Monitoring can split their spend.
# Created outside Terraform.
variable "search_catalogue_gemini_api_key_secret_id" {
  description = "Secret Manager id of the Gemini API key the search catalogue Job mounts as GEMINI_API_KEY, such as dfo-prod-search-catalogue-gemini-api-key. The secret must hold a version before apply."
  type        = string
}

data "google_secret_manager_secret" "search_catalogue_gemini" {
  secret_id = var.search_catalogue_gemini_api_key_secret_id
}

# Keyed by secret id, so a secret that moves from the mount to the retained list
# keeps its grant. Each environment root's gemini_key_moves.tf moved this grant
# to its keyed address.
resource "google_secret_manager_secret_iam_member" "search_catalogue_job_gemini_accessor" {
  for_each = setunion(
    [data.google_secret_manager_secret.search_catalogue_gemini.secret_id],
    var.gemini_api_key_retained_secret_ids,
  )

  project   = data.google_secret_manager_secret.search_catalogue_gemini.project
  secret_id = each.value
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.search_catalogue_job.member
}

resource "google_storage_bucket_iam_member" "search_catalogue_apis_runtime_viewer" {
  bucket = google_storage_bucket.search_catalogue.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${module.apis_service.runtime_service_account_email}"
}

resource "google_service_account_iam_member" "search_catalogue_job_deployer_act_as" {
  service_account_id = google_service_account.search_catalogue_job.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${data.google_service_account.apis_deployer.email}"
}

variable "search_catalogue_bootstrap_image" {
  description = "Overrides the image the search catalogue Job is created with. The deploy pipeline replaces it per execution; null (the default) bootstraps from local.live_apis_image, the tag the apis service is currently running."
  type        = string
  default     = null
}

resource "google_cloud_run_v2_job" "search_catalogue" {
  name     = "${var.namespace}-search-catalogue"
  location = var.region
  project  = var.project_id

  deletion_protection = var.stateless_deletion_protection

  template {
    template {
      service_account = google_service_account.search_catalogue_job.email

      # No retry. A failed build waits for the next publish, deploy or tick.
      max_retries = 0

      # Equal to _MAX_RUN_SECONDS in dfo-apis's search.catalogue.job, which also
      # uses it as the grace before pruning old builds. A run that meets a held
      # lease waits up to one lease (LEASE_TTL_SECONDS, 600), so the timeout
      # leaves it time to build and publish after that.
      timeout = "1800s"

      containers {
        image   = coalesce(var.search_catalogue_bootstrap_image, local.live_apis_image)
        command = ["python"]
        args    = ["-m", "search.catalogue.job"]

        # Every v2 setting and the principal group, identical to the API service's.
        dynamic "env" {
          for_each = local.v2_container_env
          content {
            name  = env.key
            value = env.value
          }
        }
        # The job loads the coverage index and the origin catalogue that the
        # apis service has, so the memory matches the service's and grows with
        # the same data. One CPU is enough because the run waits on Gemini and
        # the graph.
        resources {
          limits = {
            cpu    = "1"
            memory = "4Gi"
          }
        }

        env {
          name  = "SEARCH_CATALOGUE_URI"
          value = "gs://${google_storage_bucket.search_catalogue.name}/"
        }

        env {
          name  = "ORIGIN_CATALOGUE_URI"
          value = "gs://${google_storage_bucket.origin_catalogue.name}/"
        }

        dynamic "env" {
          for_each = var.graph_release_coverage ? [1] : []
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

        # The apis service's engine settings (main.tf), so that a build checks
        # each example against the engine that users' requests reach.
        # SEARCH_GRAPH_TOKEN stays unset, as README.md explains. The job builds
        # its graph client with an unknown generation, so it takes no
        # DFO_GRAPH_GENERATION_SERVICE.
        env {
          name  = "SEARCH_GRAPH_BASE"
          value = var.search_graph_base
        }

        env {
          name  = "SEARCH_ENGINE_MODEL"
          value = var.search_engine_model
        }

        env {
          name  = "UN_GRAPH_BASE_URL"
          value = var.un_graph_base_url
        }

        env {
          name = "GEMINI_API_KEY"
          value_source {
            secret_key_ref {
              secret  = data.google_secret_manager_secret.search_catalogue_gemini.secret_id
              version = "latest"
            }
          }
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
    google_secret_manager_secret_iam_member.search_catalogue_job_gemini_accessor,
    google_storage_bucket_iam_member.search_catalogue_job_object_user,
    google_storage_bucket_iam_member.search_catalogue_job_origin_catalogue_viewer,
  ]
}

resource "google_cloud_run_v2_job_iam_member" "search_catalogue_deployer_run_developer" {
  project  = google_cloud_run_v2_job.search_catalogue.project
  location = google_cloud_run_v2_job.search_catalogue.location
  name     = google_cloud_run_v2_job.search_catalogue.name
  role     = "roles/run.developer"
  member   = "serviceAccount:${data.google_service_account.apis_deployer.email}"
}

output "search_catalogue_job_name" {
  description = "Name of the search catalogue Job. The deploy workflow runs `gcloud run jobs update --image` against it with each new dfo-apis image."
  value       = google_cloud_run_v2_job.search_catalogue.name
}

resource "google_service_account" "search_catalogue_scheduler" {
  count = var.search_catalogue_tick ? 1 : 0

  project      = var.project_id
  account_id   = "${var.namespace}-search-cat-scheduler"
  display_name = "Search catalogue job Cloud Scheduler trigger"
}

resource "google_cloud_run_v2_job_iam_member" "search_catalogue_scheduler_invoker" {
  count = var.search_catalogue_tick ? 1 : 0

  project  = google_cloud_run_v2_job.search_catalogue.project
  location = google_cloud_run_v2_job.search_catalogue.location
  name     = google_cloud_run_v2_job.search_catalogue.name
  role     = "roles/run.invoker"
  member   = google_service_account.search_catalogue_scheduler[0].member
}

resource "google_cloud_scheduler_job" "search_catalogue" {
  count = var.search_catalogue_tick ? 1 : 0

  name      = "${var.namespace}-search-catalogue-tick"
  project   = var.project_id
  region    = var.region
  schedule  = "*/15 * * * *"
  time_zone = "Etc/UTC"

  http_target {
    http_method = "POST"
    uri         = "https://${var.region}-run.googleapis.com/apis/run.googleapis.com/v1/namespaces/${var.project_id}/jobs/${google_cloud_run_v2_job.search_catalogue.name}:run"

    oauth_token {
      service_account_email = google_service_account.search_catalogue_scheduler[0].email
      scope                 = "https://www.googleapis.com/auth/cloud-platform"
    }
  }

  depends_on = [
    google_project_service.cloudscheduler,
    google_cloud_run_v2_job_iam_member.search_catalogue_scheduler_invoker,
  ]
}

# Logged for each example that has no data at a place it should, or that the
# engine fails to answer. The run still publishes when at least five lines pass,
# so only this metric shows the drop.
resource "google_logging_metric" "search_catalogue_line_dropped" {
  name    = "${var.namespace}-search-catalogue-line-dropped"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.search_catalogue.name}"
    resource.labels.location="${var.region}"
    jsonPayload.event="search_catalogue_line_dropped"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# A Scheduler that stops starting the job shows only as this line's absence.
# Without the tick a quiet hour is normal, so the metric and its alert go with
# the tick.
resource "google_logging_metric" "search_catalogue_heartbeat" {
  count = var.search_catalogue_tick ? 1 : 0

  name    = "${var.namespace}-search-catalogue-heartbeat"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.search_catalogue.name}"
    resource.labels.location="${var.region}"
    jsonPayload.event="search_catalogue_job_heartbeat"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# graph_release.tf explains the failure this avoids.
resource "time_sleep" "search_catalogue_metric_propagation" {
  depends_on = [
    google_logging_metric.search_catalogue_line_dropped,
    google_logging_metric.search_catalogue_heartbeat,
  ]
  create_duration = "120s"
}

# Covers the failures the job logs (`search_catalogue_job_failed` and
# `search_catalogue_job_refused`) and those that reach no log line, such as an
# import error, an out-of-memory kill or a timeout.
resource "google_monitoring_alert_policy" "search_catalogue_failed" {
  project      = var.project_id
  display_name = "Search catalogue build failed or refused"
  combiner     = "OR"

  conditions {
    display_name = "search catalogue Job execution failed"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND resource.labels.job_name=\"${google_cloud_run_v2_job.search_catalogue.name}\" AND resource.labels.location=\"${var.region}\" AND metric.type=\"run.googleapis.com/job/completed_execution_count\" AND metric.labels.result=\"failed\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "900s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "3600s"
  }
}

resource "google_monitoring_alert_policy" "search_catalogue_line_dropped" {
  project      = var.project_id
  display_name = "Search catalogue dropped an example"
  combiner     = "OR"

  depends_on = [time_sleep.search_catalogue_metric_propagation]

  # ALIGN_SUM, for the reason in graph_release.tf.
  conditions {
    display_name = "search_catalogue_line_dropped logged"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.search_catalogue_line_dropped.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "900s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "3600s"
  }
}

# A policy of its own, as origin_catalogue.tf explains. 3600 s exceeds the 1800
# s task timeout plus one cycle, so one hung or timed-out build cannot open the
# alert.
resource "google_monitoring_alert_policy" "search_catalogue_heartbeat" {
  count = var.search_catalogue_tick ? 1 : 0

  project      = var.project_id
  display_name = "Search catalogue job not running"
  combiner     = "OR"

  depends_on = [time_sleep.search_catalogue_metric_propagation]

  conditions {
    display_name = "no search_catalogue_job_heartbeat for 3600s"

    condition_absent {
      filter   = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.search_catalogue_heartbeat[0].name}\""
      duration = "3600s"

      aggregations {
        alignment_period   = "900s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "604800s"
  }
}
