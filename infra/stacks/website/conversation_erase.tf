# The conversation erasure: a Cloud Run Job running dfo-website's
# `node dist/erase-conversations.cjs` once a day, while
# var.conversation_erase_enabled is true. It has the harness erase its copy of
# each Studio conversation that was deleted, or whose account was (dfo-website
# docs/development.md, "Conversation erasure"). It counts what is due until
# var.conversation_erase_apply is true.

locals {
  conversation_erase_name = "${local.website_name}-conversation-erase"
}

variable "conversation_erase_enabled" {
  description = "Whether the daily conversation erasure runs. False (the default) creates the Scheduler trigger paused and the alert disabled, so the stack applies before the website image with the job and the harness with the erase route are deployed. Set true once both are live."
  type        = bool
  default     = false
}

variable "conversation_erase_apply" {
  description = "Whether the daily conversation erasure erases. False counts what is due and writes nothing. True is permanent: the first two runs erase every conversation deleted so far."
  type        = bool
  default     = false
}

resource "google_cloud_run_v2_job" "website_conversation_erase" {
  name     = local.conversation_erase_name
  location = var.region
  project  = var.project_id

  deletion_protection = var.stateless_deletion_protection

  template {
    template {
      service_account = module.website_service.runtime_service_account_email

      # The next day's run sends what a failed one left.
      max_retries = 0
      timeout     = "1800s"

      containers {
        # The deploy pipeline replaces the image. This one has no node, so a
        # Job the pipeline has not moved fails on the command.
        image   = "gcr.io/cloudrun/hello"
        command = ["node"]
        args    = concat(["dist/erase-conversations.cjs"], var.conversation_erase_apply ? ["--apply"] : [])

        resources {
          limits = {
            cpu    = "1"
            memory = "512Mi"
          }
        }

        # The service's connection settings (main.tf), as its runtime user.
        env {
          name  = "WEBSITE_DB_HOST"
          value = var.platform_dns_name
        }

        env {
          name  = "WEBSITE_DB_NAME"
          value = google_sql_database.website.name
        }

        env {
          name  = "WEBSITE_DB_USER"
          value = google_sql_user.website_runtime.name
        }

        env {
          name  = "WEBSITE_DB_INSTANCE_CONNECTION_NAME"
          value = var.platform_postgres_connection_name
        }

        env {
          name  = "STUDIO_API_BASE"
          value = var.studio_api_base
        }

        # The service's own token, on which the runtime account holds accessor
        # through module.website_service.
        env {
          name = "STUDIO_TOKEN"
          value_source {
            secret_key_ref {
              secret  = data.google_secret_manager_secret.studio_api_token.secret_id
              version = "latest"
            }
          }
        }
      }

      # The service's private path to Postgres. The harness is reached over
      # its public run.app URL on the default route.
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
      client,
      client_version,
    ]
  }

  depends_on = [
    module.website_service,
    google_project_iam_member.website_cloudsql_client,
    google_project_iam_member.website_cloudsql_login,
  ]
}

# The deploy workflow's `gcloud run jobs update --image`, and a manual
# `gcloud run jobs execute`.
resource "google_cloud_run_v2_job_iam_member" "website_conversation_erase_deployer_run_developer" {
  project  = google_cloud_run_v2_job.website_conversation_erase.project
  location = google_cloud_run_v2_job.website_conversation_erase.location
  name     = google_cloud_run_v2_job.website_conversation_erase.name
  role     = "roles/run.developer"
  member   = "serviceAccount:${data.google_service_account.website_deployer.email}"
}

output "conversation_erase_job_name" {
  description = "Name of the conversation erasure Job. dfo-website's CONVERSATION_ERASE_JOB_WEBSITE in this environment's GitHub Environment."
  value       = google_cloud_run_v2_job.website_conversation_erase.name
}

# Authenticates the Scheduler's call and holds no other grant. The short form
# keeps the id within 30 characters: dfo-dev-website-stg-erase-sch (29).
resource "google_service_account" "website_conversation_erase_scheduler" {
  account_id   = "${var.namespace}-website${local.tier_suffix_short}-erase-sch"
  display_name = "Website conversation erasure Job Cloud Scheduler trigger (${var.tier})"
}

resource "google_cloud_run_v2_job_iam_member" "website_conversation_erase_scheduler_invoker" {
  project  = google_cloud_run_v2_job.website_conversation_erase.project
  location = google_cloud_run_v2_job.website_conversation_erase.location
  name     = google_cloud_run_v2_job.website_conversation_erase.name
  role     = "roles/run.invoker"
  member   = google_service_account.website_conversation_erase_scheduler.member
}

# Half an hour after the Library share check, so a failure opens at the start
# of the European working day.
resource "google_cloud_scheduler_job" "website_conversation_erase" {
  name      = "${local.conversation_erase_name}-tick"
  project   = var.project_id
  region    = var.region
  schedule  = "30 6 * * *"
  time_zone = "Etc/UTC"
  paused    = !var.conversation_erase_enabled

  http_target {
    http_method = "POST"
    uri         = "https://${var.region}-run.googleapis.com/apis/run.googleapis.com/v1/namespaces/${var.project_id}/jobs/${google_cloud_run_v2_job.website_conversation_erase.name}:run"

    oauth_token {
      service_account_email = google_service_account.website_conversation_erase_scheduler.email
      scope                 = "https://www.googleapis.com/auth/cloud-platform"
    }
  }

  depends_on = [
    google_project_service.apis,
    google_cloud_run_v2_job_iam_member.website_conversation_erase_scheduler_invoker,
  ]
}

# Opens when a day passes with no successful execution, whether the run failed
# or never started. absent_over_time covers a Job that has never succeeded.
# 26 hours is the daily schedule plus two hours, as in
# library_share_check_schedule.tf.
resource "google_monitoring_alert_policy" "conversation_erase_not_succeeding" {
  project      = var.project_id
  display_name = "Conversation erasure not succeeding on ${local.website_name}"
  combiner     = "OR"
  enabled      = var.conversation_erase_enabled

  conditions {
    display_name = "no successful conversation erasure in 26 hours"

    condition_prometheus_query_language {
      query               = "(sum(sum_over_time(run_googleapis_com:job_completed_execution_count{monitored_resource=\"cloud_run_job\",job_name=\"${google_cloud_run_v2_job.website_conversation_erase.name}\",location=\"${var.region}\",result=\"succeeded\"}[26h])) < 1) or absent_over_time(run_googleapis_com:job_completed_execution_count{monitored_resource=\"cloud_run_job\",job_name=\"${google_cloud_run_v2_job.website_conversation_erase.name}\",location=\"${var.region}\",result=\"succeeded\"}[26h])"
      duration            = "0s"
      evaluation_interval = "300s"
    }
  }

  documentation {
    mime_type = "text/markdown"
    content   = <<-EOT
      Deleted Studio conversations on ${local.website_name} are not being erased from the assistant's database. Read the last runs with `gcloud logging read 'resource.type="cloud_run_job" AND resource.labels.job_name="${google_cloud_run_v2_job.website_conversation_erase.name}"' --project=${var.project_id} --freshness=3d --limit=50`. A `conversation_erase_failed` line gives the cause: a 404 from the harness means its image has no erase route yet. No line at all means the run never started: check the Scheduler job ${google_cloud_scheduler_job.website_conversation_erase.name}, and that the deploy moved the Job off `gcr.io/cloudrun/hello`. A later run sends everything a failed one left.
    EOT
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "604800s"
  }
}
