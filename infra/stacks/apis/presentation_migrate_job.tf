# Applies the Presentation API's migrations as datasets_migrate_job.tf does for
# Datasets, and as the same account. That account has no Cloud SQL role and
# reads only the migrators' passwords, so sharing it adds one secret grant and
# no second account with superuser reach.

# A copy: the `dcp` stack builds the name and publishes no output for it.
variable "presentation_migrator_db_user" {
  description = "Postgres username of the built-in migrator role declared as google_sql_user.presentation_migrator in the `dcp` stack."
  type        = string
}

# The image must have the `presentation_store` module, or the Job exits on `No
# module named presentation_store`. local.live_apis_image has it.
variable "presentation_migrate_bootstrap_image" {
  description = "Overrides the image the migration Job is created with. The deploy pipeline replaces it per execution; null (the default) bootstraps from local.live_apis_image, the tag the apis service is currently running — always a real dfo-apis image that carries presentation_store."
  type        = string
  default     = null
}

# The runner logs in with this password over TCP at the PSC endpoint, so it
# needs no Cloud SQL IAM role and no google_sql_user.
resource "google_secret_manager_secret_iam_member" "presentation_migrator_secret_reader" {
  secret_id = var.presentation_migrator_secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.datasets_migration_runner.email}"
}

resource "google_cloud_run_v2_job" "presentation_migrate" {
  name     = "${var.namespace}-presentation-migrate"
  location = var.region
  project  = var.project_id

  deletion_protection = var.stateless_deletion_protection

  template {
    template {
      service_account = google_service_account.datasets_migration_runner.email

      # Migrations go forward only, with no rollback. A retry would re-enter a
      # database in an unknown state, so an operator reads the logs and decides.
      max_retries = 0
      timeout     = "600s"

      containers {
        image   = coalesce(var.presentation_migrate_bootstrap_image, local.live_apis_image)
        command = ["python"]
        args    = ["-m", "presentation_store.migrate", "up"]

        dynamic "env" {
          for_each = local.v2_container_env
          content {
            name  = env.key
            value = env.value
          }
        }
        # PRESENTATION_STORE_INSTANCE_CONNECTION_NAME is left out on purpose: it
        # would route through the Cloud SQL connector, which does nothing for a
        # password user.
        env {
          name  = "PRESENTATION_STORE_HOST"
          value = module.psc_network.endpoint_ip_address
        }

        env {
          name  = "PRESENTATION_STORE_PORT"
          value = "5432"
        }

        env {
          name  = "PRESENTATION_STORE_DATABASE"
          value = var.presentation_database_name
        }

        env {
          name  = "PRESENTATION_STORE_MIGRATOR_DB_USER"
          value = var.presentation_migrator_db_user
        }

        # The role that the migrations grant to, which the Datasets and
        # Presentation APIs share. The Job logs in as the migrator.
        env {
          name  = "PRESENTATION_STORE_RUNTIME_DB_USER"
          value = google_sql_user.datasets_runtime.name
        }

        env {
          name = "PRESENTATION_STORE_MIGRATOR_DB_PASSWORD"
          value_source {
            secret_key_ref {
              secret  = var.presentation_migrator_secret_id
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

  depends_on = [google_secret_manager_secret_iam_member.presentation_migrator_secret_reader]
}

resource "google_cloud_run_v2_job_iam_member" "presentation_migrate_deployer_run_developer" {
  project  = google_cloud_run_v2_job.presentation_migrate.project
  location = google_cloud_run_v2_job.presentation_migrate.location
  name     = google_cloud_run_v2_job.presentation_migrate.name
  role     = "roles/run.developer"
  member   = "serviceAccount:${data.google_service_account.apis_deployer.email}"
}

output "presentation_migrate_job_name" {
  description = "Name of the migration Job. Run it with `gcloud run jobs execute`, after `gcloud run jobs update --image` points it at the image being deployed."
  value       = google_cloud_run_v2_job.presentation_migrate.name
}
