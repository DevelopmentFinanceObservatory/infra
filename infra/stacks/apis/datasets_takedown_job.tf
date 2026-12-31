variable "datasets_takedown_image" {
  description = "Digest-pinned dfo-apis image with the takedown commands, which the takedown Job is created on. Read at creation only: the image is in lifecycle.ignore_changes, and a takedown starts by pointing the Job at the serving image."
  type        = string
  default     = null

  validation {
    condition     = can(regex("@sha256:[0-9a-f]{64}$", var.datasets_takedown_image))
    error_message = "Set datasets_takedown_image to an immutable image digest for the takedown Job."
  }
}

variable "datasets_takedown_operators" {
  description = "People or groups allowed to execute the dedicated takedown Job with argument overrides."
  type        = set(string)
  default     = []

  validation {
    condition = length(var.datasets_takedown_operators) > 0 && alltrue([
      for member in var.datasets_takedown_operators :
      can(regex("^(group|user):[^[:space:]@]+@[^[:space:]@]+$", member))
    ])
    error_message = "Name at least one takedown operator, each an explicit user or group IAM member."
  }
}

variable "datasets_edge_purge_token_version" {
  description = "Published numeric version of the production zone-scoped Cloudflare purge token."
  type        = string
  default     = null

  validation {
    condition = (
      var.namespace == "dfo-prod"
      ? can(regex("^[1-9][0-9]*$", var.datasets_edge_purge_token_version))
      : var.datasets_edge_purge_token_version == null
    )
    error_message = "Production needs a published purge token version, and no other environment takes one."
  }
}

variable "datasets_edge_purge_zone_id" {
  description = "Production Cloudflare zone ID. Use the same zone as the production edge stack."
  type        = string
  default     = null

  validation {
    condition = (
      var.namespace == "dfo-prod"
      ? can(regex("^[0-9a-f]{32}$", var.datasets_edge_purge_zone_id))
      : var.datasets_edge_purge_zone_id == null
    )
    error_message = "Production needs a Cloudflare zone ID, and no other environment takes one."
  }
}

resource "google_secret_manager_secret" "datasets_edge_purge" {
  count     = var.namespace == "dfo-prod" ? 1 : 0
  secret_id = "${var.namespace}-cloudflare-datasets-purge"

  replication {
    auto {}
  }
}

resource "google_service_account" "datasets_takedown" {
  project      = var.project_id
  account_id   = "${var.namespace}-datasets-takedown"
  display_name = "Datasets and component takedown Job"
}

resource "google_secret_manager_secret_iam_member" "datasets_edge_purge" {
  count     = var.namespace == "dfo-prod" ? 1 : 0
  secret_id = google_secret_manager_secret.datasets_edge_purge[0].secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.datasets_takedown.member
}

# Replacing an existing object with a tombstone needs both create and delete.
# Grant only the four object permissions, on the two Datasets buckets.
resource "google_project_iam_custom_role" "datasets_takedown_objects" {
  project     = var.project_id
  role_id     = "datasetsTakedownObjects"
  title       = "Datasets takedown objects"
  permissions = ["storage.objects.create", "storage.objects.delete", "storage.objects.get", "storage.objects.list"]
}

resource "google_storage_bucket_iam_member" "datasets_takedown_objects" {
  for_each = toset([var.datasets_working_bucket_name, var.datasets_pinned_bucket_name])
  bucket   = each.value
  role     = google_project_iam_custom_role.datasets_takedown_objects.id
  member   = google_service_account.datasets_takedown.member
}

# A takedown reads the served graph release to find the same table under
# another dataset, such as another unit.
resource "google_storage_bucket_iam_member" "datasets_takedown_graph_release" {
  count  = var.graph_release_serving ? 1 : 0
  bucket = google_storage_bucket.graph_release.name
  role   = "roles/storage.objectViewer"
  member = google_service_account.datasets_takedown.member
}

resource "google_project_iam_member" "datasets_takedown_sql_client" {
  project = var.project_id
  role    = "roles/cloudsql.client"
  member  = google_service_account.datasets_takedown.member
}

resource "google_project_iam_member" "datasets_takedown_sql_login" {
  project = var.project_id
  role    = google_project_iam_custom_role.cloudsql_login_only.id
  member  = google_service_account.datasets_takedown.member
}

resource "google_sql_user" "datasets_takedown" {
  name           = trimsuffix(google_service_account.datasets_takedown.email, ".gserviceaccount.com")
  instance       = var.platform_postgres_instance_name
  type           = "CLOUD_IAM_SERVICE_ACCOUNT"
  database_roles = [google_sql_user.datasets_runtime.name]

  deletion_policy = "ABANDON"
}

resource "google_cloud_run_v2_job" "datasets_takedown" {
  name     = "${var.namespace}-datasets-takedown"
  location = var.region
  project  = var.project_id

  deletion_protection = var.stateless_deletion_protection

  template {
    template {
      service_account = google_service_account.datasets_takedown.email
      max_retries     = 0
      timeout         = "3600s"

      containers {
        image   = var.datasets_takedown_image
        command = ["datasets-maintenance"]

        # The apis service opens the same release in this much memory.
        resources {
          limits = {
            cpu    = "1"
            memory = "4Gi"
          }
        }

        # The /v2 settings and the first-party accounts, identical to the API service's.
        dynamic "env" {
          for_each = local.v2_container_env
          content {
            name  = env.key
            value = env.value
          }
        }
        dynamic "env" {
          for_each = merge({
            DATASETS_ARTIFACT_BUCKET_WORKING            = var.datasets_working_bucket_name
            DATASETS_ARTIFACT_BUCKET_PINNED             = var.datasets_pinned_bucket_name
            DATASET_STORE_INSTANCE_CONNECTION_NAME      = var.platform_postgres_connection_name
            DATASET_STORE_RUNTIME_DB_USER               = google_sql_user.datasets_takedown.name
            PRESENTATION_STORE_INSTANCE_CONNECTION_NAME = var.platform_postgres_connection_name
            PRESENTATION_STORE_RUNTIME_DB_USER          = google_sql_user.datasets_takedown.name
            DFO_EDGE_PURGE_DATASET_FILES                = tostring(var.namespace == "dfo-prod")
            }, var.namespace == "dfo-prod" ? {
            CLOUDFLARE_ZONE_ID = var.datasets_edge_purge_zone_id
            } : {}, var.graph_release_serving ? {
            GRAPH_RELEASE_URI = "gs://${google_storage_bucket.graph_release.name}/"
          } : {})
          content {
            name  = env.key
            value = env.value
          }
        }

        dynamic "env" {
          for_each = var.namespace == "dfo-prod" ? [true] : []
          content {
            name = "CLOUDFLARE_PURGE_API_TOKEN"
            value_source {
              secret_key_ref {
                secret  = google_secret_manager_secret.datasets_edge_purge[0].secret_id
                version = var.datasets_edge_purge_token_version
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

  # A takedown starts by pointing the Job at the serving image, by hand, so
  # an apply keeps the image last set. No deploy moves it. An image update
  # needs the right to act as this Job's account, which can delete and
  # overwrite every object in both Datasets buckets, so the apis deployer
  # holds no role on the Job or the account.
  lifecycle {
    ignore_changes = [
      template[0].template[0].containers[0].image,
      client,
      client_version,
    ]
  }

  depends_on = [
    google_secret_manager_secret_iam_member.datasets_edge_purge,
    google_storage_bucket_iam_member.datasets_takedown_graph_release,
    google_storage_bucket_iam_member.datasets_takedown_objects,
    google_project_iam_member.datasets_takedown_sql_client,
    google_project_iam_member.datasets_takedown_sql_login,
    google_sql_provision_script.runtime_connect,
  ]
}

resource "google_cloud_run_v2_job_iam_member" "datasets_takedown_operator" {
  for_each = var.datasets_takedown_operators
  project  = var.project_id
  location = var.region
  name     = google_cloud_run_v2_job.datasets_takedown.name
  role     = "roles/run.jobsExecutorWithOverrides"
  member   = each.value
}
