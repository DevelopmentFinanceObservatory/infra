# Applies the Datasets API's migrations from the image being deployed. They must
# land before the image that expects the new schema serves traffic.

# A copy: the `dcp` stack builds the name and publishes no output for it.
variable "datasets_migrator_db_user" {
  description = "Postgres username of the built-in migrator role declared as google_sql_user.datasets_migrator in the `dcp` stack."
  type        = string
}

# A real dfo-apis image, since a placeholder exits 0 without touching the
# database, and its execution would report success with nothing applied.
variable "datasets_migrate_bootstrap_image" {
  description = "Overrides the image the migration Job is created with. The deploy pipeline replaces it per execution; null (the default) bootstraps from local.live_apis_image, the tag the apis service is currently running — always a real dfo-apis image that carries the migration runner."
  type        = string
  default     = null
}

resource "google_cloud_run_v2_job" "datasets_migrate" {
  name     = "${var.namespace}-datasets-migrate"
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
        image   = coalesce(var.datasets_migrate_bootstrap_image, local.live_apis_image)
        command = ["python"]
        args    = ["-m", "dataset_store.migrate", "up"]

        dynamic "env" {
          for_each = local.v2_container_env
          content {
            name  = env.key
            value = env.value
          }
        }
        # DATASET_STORE_INSTANCE_CONNECTION_NAME is left out on purpose: it
        # would route through the Cloud SQL connector, which does nothing for a
        # password user.
        env {
          name  = "DATASET_STORE_HOST"
          value = module.psc_network.endpoint_ip_address
        }

        env {
          name  = "DATASET_STORE_PORT"
          value = "5432"
        }

        env {
          name  = "DATASET_STORE_DATABASE"
          value = var.datasets_database_name
        }

        env {
          name  = "DATASET_STORE_MIGRATOR_DB_USER"
          value = var.datasets_migrator_db_user
        }

        # The role that the migrations grant to. The Job logs in as the
        # migrator.
        env {
          name  = "DATASET_STORE_RUNTIME_DB_USER"
          value = google_sql_user.datasets_runtime.name
        }

        # Migration 0012 makes this user a member of the runtime role.
        env {
          name  = "DATASET_STORE_WORKER_DB_USER"
          value = google_sql_user.datasets_worker_runtime.name
        }

        env {
          name = "DATASET_STORE_MIGRATOR_DB_PASSWORD"
          value_source {
            secret_key_ref {
              secret  = var.datasets_migrator_secret_id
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
    google_secret_manager_secret_iam_member.datasets_migrator_secret_reader,
    google_sql_user.datasets_worker_runtime,
  ]
}

resource "google_cloud_run_v2_job_iam_member" "datasets_migrate_deployer_run_developer" {
  project  = google_cloud_run_v2_job.datasets_migrate.project
  location = google_cloud_run_v2_job.datasets_migrate.location
  name     = google_cloud_run_v2_job.datasets_migrate.name
  role     = "roles/run.developer"
  member   = "serviceAccount:${data.google_service_account.apis_deployer.email}"
}

output "datasets_migrate_job_name" {
  description = "Name of the migration Job. Run it with `gcloud run jobs execute`, after `gcloud run jobs update --image` points it at the image being deployed."
  value       = google_cloud_run_v2_job.datasets_migrate.name
}
