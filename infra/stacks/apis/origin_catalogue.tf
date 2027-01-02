# A job that builds the table of every provenance (DFO, base Data Commons and
# the UN System Data Commons) with its variables and topics. The apis service
# and the datasets worker load it at startup. The job publishes each build under
# "format-<n>/versions/<build id>/" and moves "format-<n>/current.json" last.

# A bucket of its own, because the Datasets working bucket expires objects after
# 30 days, which would delete `current.json` in a quiet month, and so that the
# job's write access reaches only its artifact.
resource "google_storage_bucket" "origin_catalogue" {
  name                        = "${var.namespace}-origin-catalogue-${var.project_id}"
  project                     = var.project_id
  location                    = var.region
  uniform_bucket_level_access = true

  # No lifecycle_rule: the job prunes old builds itself, and an age rule could
  # delete the build that the pointer names.
}

output "origin_catalogue_bucket_name" {
  description = "Name of the origin catalogue artifact bucket. The job publishes under \"format-<n>/versions/<build id>/\" plus a \"format-<n>/current.json\" pointer; dfo-apis's ORIGIN_CATALOGUE_URI reads gs://<this>/."
  value       = google_storage_bucket.origin_catalogue.name
}

resource "google_service_account" "origin_catalogue_job" {
  project      = var.project_id
  account_id   = "${var.namespace}-origin-catalogue-job"
  display_name = "Origin catalogue build job"
}

# EXTERNAL_QUERY against Spanner runs as the caller, since the connection has no
# delegate identity, so the job needs the Spanner grants as well as the two
# BigQuery ones. It opens no BigQuery Storage read session, so it has no
# roles/bigquery.readSessionUser.
resource "google_project_iam_member" "origin_catalogue_job_bigquery_job_user" {
  project = local.datacommons_project_id
  role    = "roles/bigquery.jobUser"
  member  = google_service_account.origin_catalogue_job.member
}

resource "google_bigquery_connection_iam_member" "origin_catalogue_job_connection_user" {
  project       = local.datacommons_project_id
  location      = var.region
  connection_id = var.dc_spanner_connection_id
  role          = "roles/bigquery.connectionUser"
  member        = google_service_account.origin_catalogue_job.member
}

resource "google_spanner_database_iam_member" "origin_catalogue_job_spanner_reader" {
  # Unset outside use_dev_mixer: dev and prod state record no project, so
  # setting one would replace the grant.
  project  = var.use_dev_mixer ? local.datacommons_project_id : null
  instance = var.dc_spanner_instance_id
  database = var.dc_spanner_database_id
  role     = "roles/spanner.databaseReader"
  member   = google_service_account.origin_catalogue_job.member
}

resource "google_spanner_instance_iam_member" "origin_catalogue_job_spanner_instance_viewer" {
  # Unset outside use_dev_mixer, as above.
  project  = var.use_dev_mixer ? local.datacommons_project_id : null
  instance = var.dc_spanner_instance_id
  role     = "roles/spanner.viewer"
  member   = google_service_account.origin_catalogue_job.member
}

resource "google_storage_bucket_iam_member" "origin_catalogue_job_object_user" {
  bucket = google_storage_bucket.origin_catalogue.name
  role   = "roles/storage.objectUser"
  member = google_service_account.origin_catalogue_job.member
}

resource "google_storage_bucket_iam_member" "origin_catalogue_apis_runtime_viewer" {
  bucket = google_storage_bucket.origin_catalogue.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${module.apis_service.runtime_service_account_email}"
}

resource "google_storage_bucket_iam_member" "origin_catalogue_datasets_worker_viewer" {
  bucket = google_storage_bucket.origin_catalogue.name
  role   = "roles/storage.objectViewer"
  member = google_service_account.datasets_worker.member
}

resource "google_service_account_iam_member" "origin_catalogue_job_deployer_act_as" {
  service_account_id = google_service_account.origin_catalogue_job.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${data.google_service_account.apis_deployer.email}"
}

variable "origin_catalogue_bootstrap_image" {
  description = "Overrides the image both the scheduled and the candidate origin catalogue Job are created with. The deploy pipeline replaces it per execution; null (the default) bootstraps from local.live_apis_image, the tag the apis service is currently running."
  type        = string
  default     = null
}

# Shared by the scheduled and the candidate Job, so that the candidate builds
# exactly what the scheduled Job would on the same image. `lifecycle` and
# `depends_on` cannot come from a local, so each Job repeats them.
locals {
  origin_catalogue_job = {
    # No retry: the next tick comes within 15 minutes, and the job's lease
    # already keeps two executions from building at once.
    max_retries = 0

    # Must equal _MAX_RUN_SECONDS in dfo-apis's origin_catalogue.job. A lease
    # lapses after that long because Cloud Run has killed its holder by then.
    timeout = "7200s"

    image   = coalesce(var.origin_catalogue_bootstrap_image, local.live_apis_image)
    command = ["python"]
    args    = ["-m", "dfo_data_tools.indexes.origin_catalogue.build.job"]

    # A build peaks at about 560 MiB, and 2Gi leaves room for the base variable
    # table to grow. One CPU is enough because the run waits on the mixer.
    limits = {
      cpu    = "1"
      memory = var.graph_publish_documents ? "4Gi" : "2Gi"
    }

    service_account = google_service_account.origin_catalogue_job.email

    vpc_network    = module.psc_network.network_id
    vpc_subnetwork = module.psc_network.subnetwork_id
    vpc_egress     = "PRIVATE_RANGES_ONLY"

    # Reordering this list plans an in-place update.
    env = concat([
      { name = "ORIGIN_CATALOGUE_URI", value = "gs://${google_storage_bucket.origin_catalogue.name}/" },
      { name = "ORIGIN_CATALOGUE_BQ_CONNECTION", value = "${local.datacommons_project_id}.${var.region}.${var.dc_spanner_connection_id}" },
      # The dev graph serves reads anonymously, so DATASETS_GRAPH_TOKEN stays
      # unset, as on the apis service.
      { name = "DATASETS_GRAPH_BASE_URL", value = var.datasets_graph_base_url },
      { name = "UN_GRAPH_BASE_URL", value = var.un_graph_base_url },
      ], var.graph_publish_documents ? [
      { name = "DFO_PUBLISH_DOCUMENTS", value = "true" },
      { name = "DFO_GRAPH_READER_FORMATS", value = jsonencode(var.graph_reader_formats) },
      { name = "ORIGIN_CATALOGUE_UN_SYSTEM_ENABLED", value = tostring(local.document_un_enabled) },
      { name = "GRAPH_DCP_BASE_URL", value = var.graph_dcp_base_url },
      { name = "GRAPH_RELEASE_URI", value = "gs://${google_storage_bucket.graph_release.name}/" },
      { name = "DATACOMMONS_SERVICE_NAME", value = local.datacommons_service_resource },
    ] : [])
  }
}

resource "google_cloud_run_v2_job" "origin_catalogue" {
  name     = "${var.namespace}-origin-catalogue"
  location = var.region
  project  = var.project_id

  deletion_protection = var.stateless_deletion_protection

  template {
    template {
      service_account = local.origin_catalogue_job.service_account
      max_retries     = local.origin_catalogue_job.max_retries
      timeout         = local.origin_catalogue_job.timeout

      containers {
        image   = local.origin_catalogue_job.image
        command = local.origin_catalogue_job.command
        args    = local.origin_catalogue_job.args

        # Every v2 setting and the principal group, identical to the API service's.
        dynamic "env" {
          for_each = local.v2_container_env
          content {
            name  = env.key
            value = env.value
          }
        }
        resources {
          limits = local.origin_catalogue_job.limits
        }

        dynamic "env" {
          for_each = local.origin_catalogue_job.env
          content {
            name  = env.value.name
            value = env.value.value
          }
        }
      }

      vpc_access {
        network_interfaces {
          network    = local.origin_catalogue_job.vpc_network
          subnetwork = local.origin_catalogue_job.vpc_subnetwork
        }
        egress = local.origin_catalogue_job.vpc_egress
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
    google_bigquery_connection_iam_member.origin_catalogue_job_connection_user,
    google_storage_bucket_iam_member.origin_catalogue_job_object_user,
    google_cloud_run_v2_service_iam_member.catalogue_documents_viewer,
    google_storage_bucket_iam_member.catalogue_release_reader,
    google_storage_bucket_iam_member.catalogue_document_writer,
    google_storage_bucket_iam_member.catalogue_release_lease,
    module.graph_document_check,
  ]
}

resource "google_cloud_run_v2_job_iam_member" "origin_catalogue_deployer_run_developer" {
  project  = google_cloud_run_v2_job.origin_catalogue.project
  location = google_cloud_run_v2_job.origin_catalogue.location
  name     = google_cloud_run_v2_job.origin_catalogue.name
  role     = "roles/run.developer"
  member   = "serviceAccount:${data.google_service_account.apis_deployer.email}"
}

output "origin_catalogue_job_name" {
  description = "Name of the scheduled origin catalogue Job. The deploy workflow moves it to the new image with `gcloud run jobs update --image` after traffic moves, so its scheduled runs refresh the format root the serving image reads."
  value       = google_cloud_run_v2_job.origin_catalogue.name
}

# dfo-apis's deploy moves this Job to the new image and runs it before traffic
# moves, so a catalogue format change is built and checked on the image that
# will serve it while the scheduled Job stays on the serving image. It has no
# Scheduler trigger, and the alert filters below name the scheduled Job exactly,
# so its executions neither alert nor count as a heartbeat.
resource "google_cloud_run_v2_job" "origin_catalogue_candidate" {
  name     = "${var.namespace}-origin-catalogue-candidate"
  location = var.region
  project  = var.project_id

  deletion_protection = var.stateless_deletion_protection

  template {
    template {
      service_account = local.origin_catalogue_job.service_account
      max_retries     = local.origin_catalogue_job.max_retries
      timeout         = local.origin_catalogue_job.timeout

      containers {
        image   = local.origin_catalogue_job.image
        command = local.origin_catalogue_job.command
        args    = local.origin_catalogue_job.args

        # Every v2 setting and the principal group, identical to the API service's.
        dynamic "env" {
          for_each = local.v2_container_env
          content {
            name  = env.key
            value = env.value
          }
        }
        resources {
          limits = local.origin_catalogue_job.limits
        }

        dynamic "env" {
          for_each = local.origin_catalogue_job.env
          content {
            name  = env.value.name
            value = env.value.value
          }
        }
      }

      vpc_access {
        network_interfaces {
          network    = local.origin_catalogue_job.vpc_network
          subnetwork = local.origin_catalogue_job.vpc_subnetwork
        }
        egress = local.origin_catalogue_job.vpc_egress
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
    google_bigquery_connection_iam_member.origin_catalogue_job_connection_user,
    google_storage_bucket_iam_member.origin_catalogue_job_object_user,
    google_cloud_run_v2_service_iam_member.catalogue_documents_viewer,
    google_storage_bucket_iam_member.catalogue_release_reader,
    google_storage_bucket_iam_member.catalogue_document_writer,
    google_storage_bucket_iam_member.catalogue_release_lease,
    module.graph_document_check,
  ]
}

resource "google_cloud_run_v2_job_iam_member" "origin_catalogue_candidate_deployer_run_developer" {
  project  = google_cloud_run_v2_job.origin_catalogue_candidate.project
  location = google_cloud_run_v2_job.origin_catalogue_candidate.location
  name     = google_cloud_run_v2_job.origin_catalogue_candidate.name
  role     = "roles/run.developer"
  member   = "serviceAccount:${data.google_service_account.apis_deployer.email}"
}

output "origin_catalogue_candidate_job_name" {
  description = "Name of the unscheduled origin catalogue candidate Job. The deploy workflow points it at the new image and runs a verify, a build and a verify execution against it before the datasets worker moves and before traffic moves."
  value       = google_cloud_run_v2_job.origin_catalogue_candidate.name
}

resource "google_service_account" "origin_catalogue_scheduler" {
  project      = var.project_id
  account_id   = "${var.namespace}-origin-cat-scheduler"
  display_name = "Origin catalogue job Cloud Scheduler trigger"
}

resource "google_cloud_run_v2_job_iam_member" "origin_catalogue_scheduler_invoker" {
  project  = google_cloud_run_v2_job.origin_catalogue.project
  location = google_cloud_run_v2_job.origin_catalogue.location
  name     = google_cloud_run_v2_job.origin_catalogue.name
  role     = "roles/run.invoker"
  member   = google_service_account.origin_catalogue_scheduler.member
}

resource "google_cloud_scheduler_job" "origin_catalogue" {
  name      = "${var.namespace}-origin-catalogue-tick"
  project   = var.project_id
  region    = var.region
  schedule  = "*/15 * * * *"
  time_zone = "Etc/UTC"

  http_target {
    http_method = "POST"
    uri         = "https://${var.region}-run.googleapis.com/apis/run.googleapis.com/v1/namespaces/${var.project_id}/jobs/${google_cloud_run_v2_job.origin_catalogue.name}:run"

    oauth_token {
      service_account_email = google_service_account.origin_catalogue_scheduler.email
      scope                 = "https://www.googleapis.com/auth/cloud-platform"
    }
  }

  depends_on = [
    google_project_service.cloudscheduler,
    google_cloud_run_v2_job_iam_member.origin_catalogue_scheduler_invoker,
  ]
}

# Logged when an identity has gone unpublished for more than one cycle,
# including while IngestionLock holds the job off, and when the published build
# is older than a week plus one run and one cycle.
resource "google_logging_metric" "origin_catalogue_stale" {
  name    = "${var.namespace}-origin-catalogue-publish-stale"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.origin_catalogue.name}"
    resource.labels.location="${var.region}"
    jsonPayload.event="origin_catalogue_publish_stale"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# A build whose UN read fails reuses the published build's UN tables, publishes
# and exits 0, so the stale line never covers UN data that stops refreshing.
resource "google_logging_metric" "origin_catalogue_un_carried" {
  name    = "${var.namespace}-origin-catalogue-un-carried"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.origin_catalogue.name}"
    resource.labels.location="${var.region}"
    jsonPayload.event=("origin_catalogue_job_un_carried_forward" OR "origin_catalogue_job_un_retry_failed")
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# Every run that exits 0 logs this last. A Scheduler that stops starting the job
# shows only as its absence.
resource "google_logging_metric" "origin_catalogue_heartbeat" {
  name    = "${var.namespace}-origin-catalogue-heartbeat"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.origin_catalogue.name}"
    resource.labels.location="${var.region}"
    jsonPayload.event="origin_catalogue_job_heartbeat"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# graph_release.tf explains the failure this avoids.
resource "time_sleep" "origin_catalogue_metric_propagation" {
  # Keyed on the names, so a metric added to a stack that already applied waits
  # too.
  triggers = {
    metrics = join(",", [
      google_logging_metric.origin_catalogue_stale.name,
      google_logging_metric.origin_catalogue_heartbeat.name,
      google_logging_metric.origin_catalogue_un_carried.name,
    ])
  }
  create_duration = "120s"
}

resource "google_monitoring_alert_policy" "origin_catalogue_stale" {
  project      = var.project_id
  display_name = "Origin catalogue build failed, publish stale or UN tables not refreshing"
  combiner     = "OR"

  depends_on = [time_sleep.origin_catalogue_metric_propagation]

  # ALIGN_SUM, for the reason in graph_release.tf.
  conditions {
    display_name = "origin_catalogue_publish_stale logged"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.origin_catalogue_stale.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "900s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  conditions {
    display_name = "origin catalogue Job execution failed"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND resource.labels.job_name=\"${google_cloud_run_v2_job.origin_catalogue.name}\" AND resource.labels.location=\"${var.region}\" AND metric.type=\"run.googleapis.com/job/completed_execution_count\" AND metric.labels.result=\"failed\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "900s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  # The job retries the UN read on every run while the published build has old
  # UN tables, and a run lasts at most 7200 s, so a lasting failure puts at
  # least two lines in any 6 hours. One failure that its retry clears stays
  # quiet.
  conditions {
    display_name = "origin catalogue UN read failed twice in 6 hours"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.origin_catalogue_un_carried.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 1
      duration        = "0s"

      aggregations {
        alignment_period   = "21600s"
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
# absence incident while the heartbeat is missing. 9000 s exceeds the 7200 s
# task timeout plus one cycle, so one hung or timed-out build cannot open the
# alert. A run that finds the build lease held still logs a heartbeat.
resource "google_monitoring_alert_policy" "origin_catalogue_heartbeat" {
  project      = var.project_id
  display_name = "Origin catalogue job not running"
  combiner     = "OR"

  depends_on = [time_sleep.origin_catalogue_metric_propagation]

  conditions {
    display_name = "no origin_catalogue_job_heartbeat for 9000s"

    condition_absent {
      filter   = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.origin_catalogue_heartbeat.name}\""
      duration = "9000s"

      aggregations {
        alignment_period   = "900s"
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

resource "google_cloud_run_v2_service_iam_member" "catalogue_documents_viewer" {
  count    = var.graph_publish_documents ? 1 : 0
  project  = local.datacommons_project_id
  location = var.region
  name     = var.datacommons_service_name
  role     = "roles/run.viewer"
  member   = google_service_account.origin_catalogue_job.member
}

resource "google_storage_bucket_iam_member" "catalogue_release_reader" {
  count  = var.graph_publish_documents ? 1 : 0
  bucket = google_storage_bucket.graph_release.name
  role   = "roles/storage.objectViewer"
  member = google_service_account.origin_catalogue_job.member
}

resource "google_storage_bucket_iam_member" "catalogue_release_lease" {
  count  = var.graph_publish_documents ? 1 : 0
  bucket = google_storage_bucket.graph_release.name
  role   = "roles/storage.objectUser"
  member = google_service_account.origin_catalogue_job.member
  condition {
    title      = "manage_release_lease"
    expression = "resource.name == 'projects/_/buckets/${google_storage_bucket.graph_release.name}/objects/lease.json'"
  }
}

resource "google_storage_bucket_iam_member" "catalogue_document_writer" {
  count  = var.graph_publish_documents ? 1 : 0
  bucket = google_storage_bucket.graph_release.name
  role   = "roles/storage.objectCreator"
  member = google_service_account.origin_catalogue_job.member
  condition {
    title      = "create_graph_documents"
    expression = "resource.name.startsWith('projects/_/buckets/${google_storage_bucket.graph_release.name}/objects/graph-documents-v1/')"
  }
}
