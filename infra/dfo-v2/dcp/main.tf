terraform {
  backend "gcs" {
    bucket = "tf-state-v2-fin-observatory"
    prefix = "terraform/state/dfo-v2/dcp"
  }
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 7.24.0"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.7.0"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

resource "google_project_service" "backend" {
  for_each = toset([
    "spanner.googleapis.com",
    "bigquery.googleapis.com",
    "bigqueryconnection.googleapis.com",
    "bigqueryreservation.googleapis.com",
    "aiplatform.googleapis.com",
  ])
  project            = var.project_id
  service            = each.key
  disable_on_destroy = false
}

# Use the two upstream v1.1.7 modules directly. The ingestion workflow
# and keys stored as plaintext in state are unnecessary for replay.
module "spanner" {
  source = "git::https://github.com/datacommonsorg/datacommons.git//infra/dcp/modules/spanner?ref=d78e300413ffe76e1fc161cbc19a68b954ba0128"

  project_id                         = var.project_id
  region                             = var.region
  instance_name                      = var.namespace
  create_instance                    = true
  create_database                    = true
  processing_units                   = 1000
  stateful_deletion_protection       = true
  enable_bigquery_connection         = true
  create_bigquery_reservation        = true
  bigquery_reservation_slot_capacity = 0
  bigquery_reservation_max_slots     = 100

  depends_on = [google_project_service.backend]
}

resource "google_secret_manager_secret" "dc_key" {
  secret_id = "dfo-v2-dc-api-key"
  replication {
    auto {}
  }
}

resource "google_secret_manager_secret" "maps_key" {
  secret_id = "dfo-v2-maps-api-key"
  replication {
    user_managed {
      replicas {
        location = var.region
      }
    }
  }
}

locals {
  # The combined image checks both variables before starting the private mixer.
  serving_secrets = var.serving == null ? [] : [
    {
      name    = "DC_API_KEY"
      secret  = google_secret_manager_secret.dc_key.secret_id
      version = tostring(var.serving.key_version)
    },
    {
      name    = "MAPS_API_KEY"
      secret  = google_secret_manager_secret.maps_key.secret_id
      version = tostring(var.serving.maps_key_version)
    }
  ]
}

module "serving" {
  source = "git::https://github.com/datacommonsorg/datacommons.git//infra/dcp/modules/datacommons_services?ref=d78e300413ffe76e1fc161cbc19a68b954ba0128"
  count  = var.serving == null ? 0 : 1

  project_id                    = var.project_id
  instance_name                 = var.namespace
  region                        = var.region
  stateless_deletion_protection = true
  image                         = var.serving.image
  cpu                           = "4"
  memory                        = "16G"
  min_instances                 = 1
  max_instances                 = 2
  make_public                   = false
  mcp_search_scope              = "base_and_custom"
  website_search_scope          = "base_and_custom"
  artifacts_bucket_name         = google_storage_bucket.dc_artifacts.name
  spanner_config = {
    instance_id = module.spanner.spanner_instance_id
    database_id = module.spanner.spanner_database_id
  }
  env_vars = [
    { name = "USE_CLOUDSQL", value = "false" },
    { name = "OUTPUT_DIR", value = "gs://${google_storage_bucket_iam_member.serving[0].bucket}/ingestion/internal" },
    { name = "PROJECT_ID", value = var.project_id },
    { name = "REGION", value = var.region },
    { name = "WORKFLOW_LOCATION", value = var.region },
    { name = "INGESTION_WORKFLOW_NAME", value = "" }
  ]
  secret_env_vars = local.serving_secrets
  depends_on      = [google_project_service.backend]
}

resource "google_storage_bucket_iam_member" "serving" {
  count  = var.serving == null ? 0 : 1
  bucket = google_storage_bucket.dc_artifacts.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${module.serving[0].service_account_email}"
}

output "datacommons_service_name" {
  value = one(module.serving[*].service_name)
}

output "spanner_instance_id" {
  value = module.spanner.spanner_instance_id
}

output "spanner_database_id" {
  value = module.spanner.spanner_database_id
}
