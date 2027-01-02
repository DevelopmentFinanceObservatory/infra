# It runs as the website runtime identity, which has the grants on
# `library_artifact` and, through website_apis_invoker (main.tf), on dfo-apis.
# It exists in every tier: Library admins publish while var.library_enabled is
# false, and dfo-dev's alert proves the check before prod's Library opens.

locals {
  library_share_check_name = "${local.website_name}-library-share-check"
}

variable "website_library_share_check_bootstrap_image" {
  description = "Image the Library share check Job is created with. The deploy pipeline replaces it per release. This value only has to be an image that cannot run the command, so an unmoved Job fails on the command and exits non-zero."
  type        = string
  default     = "gcr.io/cloudrun/hello"
}

resource "google_cloud_run_v2_job" "website_library_share_check" {
  name     = local.library_share_check_name
  location = var.region
  project  = var.project_id

  deletion_protection = var.stateless_deletion_protection

  template {
    template {
      service_account = module.website_service.runtime_service_account_email

      # The check rereads a transiently failing artifact once inside the run. A
      # retry would repeat every read and log every lasting failure a second
      # time. Each dfo-apis read can take 35 seconds and four run at a time, so
      # 3600 seconds leaves room for a Library of a few hundred slots.
      max_retries = 0
      timeout     = "3600s"

      containers {
        image   = var.website_library_share_check_bootstrap_image
        command = ["node"]
        args    = ["dist/check-library-shares.cjs"]

        # The run holds every artifact's result until its summary line.
        resources {
          limits = {
            cpu    = "1"
            memory = "1Gi"
          }
        }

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
          name  = "SEARCH_API_BASE"
          value = var.search_api_base
        }

        dynamic "env" {
          for_each = local.website_share_read_env
          content {
            name  = env.key
            value = env.value
          }
        }

        dynamic "env" {
          for_each = local.website_share_read_secret_env
          content {
            name = env.key
            value_source {
              secret_key_ref {
                secret  = env.value.secret_id
                version = env.value.version
              }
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

# The actAs grant on the runtime identity comes from module.website_service's
# deployer_members.
resource "google_cloud_run_v2_job_iam_member" "website_library_share_check_deployer_run_developer" {
  project  = google_cloud_run_v2_job.website_library_share_check.project
  location = google_cloud_run_v2_job.website_library_share_check.location
  name     = google_cloud_run_v2_job.website_library_share_check.name
  role     = "roles/run.developer"
  member   = "serviceAccount:${data.google_service_account.website_deployer.email}"
}

output "library_share_check_job_name" {
  description = "Name of the Library share check Job. dfo-website's LIBRARY_SHARE_CHECK_JOB_WEBSITE in this environment's GitHub Environment. Run it with `gcloud run jobs execute <name> --wait`."
  value       = google_cloud_run_v2_job.website_library_share_check.name
}
