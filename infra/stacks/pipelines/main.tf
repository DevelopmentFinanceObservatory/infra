terraform {
  required_version = ">= 1.5"

  required_providers {
    google = {
      # 5.22.0 introduced soft_delete_policy on google_storage_bucket.
      source  = "hashicorp/google"
      version = ">= 5.22.0"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

resource "google_storage_bucket" "landing" {
  name                        = "${var.project_id}-pipelines-landing"
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"

  soft_delete_policy {
    retention_duration_seconds = 7776000 # 90 days
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "google_storage_bucket" "exports" {
  name                        = "${var.project_id}-pipelines-exports"
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"

  soft_delete_policy {
    retention_duration_seconds = 7776000 # 90 days
  }

  lifecycle {
    prevent_destroy = true
  }
}

# One dataset per pipeline, named `<source>_<dataset>`. The pipelines own the
# tables inside them.
locals {
  bigquery_datasets = toset([
    "dfo_ontology",
    "data_commons_mappings",
    "oecd_dac_codelists",
    "oecd_dac_crs",
    "dfo_shared",
    "imf_weo",
    "oecd_dac1",
    "oecd_dac2a",
    "oecd_dac2b",
    "one_climate_finance",
    "one_conversion_tables",
    "one_imputed_multilateral_sectors",
    "world_bank_ids",
  ])
}

resource "google_bigquery_dataset" "pipelines" {
  for_each = local.bigquery_datasets

  dataset_id = each.key
  location   = var.region

  delete_contents_on_destroy = false

  lifecycle {
    prevent_destroy = true
  }
}

# Dagster+ authenticates as prod's with a key minted by hand, so the key never
# reaches Terraform state. Developers impersonate dev's. The README has both
# steps.
resource "google_service_account" "runtime" {
  account_id   = "dfo-pipelines"
  display_name = "DFO pipelines runtime"
  description  = "Runs the DFO pipelines: Dagster+ in prod with a key, developers in dev by impersonation."
}

resource "google_storage_bucket_iam_member" "runtime_object_user" {
  for_each = {
    landing = google_storage_bucket.landing.name
    exports = google_storage_bucket.exports.name
  }

  bucket = each.value
  role   = "roles/storage.objectUser"
  member = google_service_account.runtime.member
}

# gcsfs reads a bucket's metadata to tell an empty bucket from a missing one,
# and tries to create the bucket when it cannot.
resource "google_storage_bucket_iam_member" "runtime_bucket_viewer" {
  for_each = {
    landing = google_storage_bucket.landing.name
    exports = google_storage_bucket.exports.name
  }

  bucket = each.value
  role   = "roles/storage.bucketViewer"
  member = google_service_account.runtime.member
}

# Ingestion syncs each bundle under dcp's ingestion_input_path, and the rest of
# the bucket belongs to the dcp workflow. force_destroy lets a rollback remove
# the folder while its objects stay in the bucket.
resource "google_storage_managed_folder" "ingestion_input" {
  bucket        = var.ingestion_artifacts_bucket_name
  name          = "ingestion/input/"
  force_destroy = true
}

resource "google_storage_managed_folder_iam_member" "runtime_ingestion_input" {
  bucket         = google_storage_managed_folder.ingestion_input.bucket
  managed_folder = google_storage_managed_folder.ingestion_input.name
  role           = "roles/storage.objectUser"
  member         = google_service_account.runtime.member
}

# readSessionUser is for the Storage Read API.
resource "google_project_iam_member" "runtime" {
  for_each = toset([
    "roles/bigquery.jobUser",
    "roles/bigquery.readSessionUser",
  ])

  project = var.project_id
  role    = each.key
  member  = google_service_account.runtime.member
}

# dcp-tools reads the workflow's definition, then starts it. The predefined
# Workflows roles also cancel executions and send callbacks, and the provider
# has no per-workflow IAM resource.
resource "google_project_iam_custom_role" "ingestion_workflow_starter" {
  project     = var.project_id
  role_id     = "pipelinesIngestionWorkflowStarter"
  title       = "Pipelines ingestion workflow starter"
  description = "workflows.workflows.get and workflows.executions.create, for starting the dcp ingestion workflow."
  permissions = [
    "workflows.workflows.get",
    "workflows.executions.create",
  ]
}

resource "google_project_iam_member" "runtime_ingestion_workflow_starter" {
  project = var.project_id
  role    = google_project_iam_custom_role.ingestion_workflow_starter.id
  member  = google_service_account.runtime.member
}

# dataEditor includes bigquery.datasets.get, which dbt's list_schemas needs to
# find these datasets.
resource "google_bigquery_dataset_iam_member" "runtime_data_editor" {
  for_each = google_bigquery_dataset.pipelines

  dataset_id = each.value.dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = google_service_account.runtime.member
}

# The developers who may impersonate the runtime account, read from a hand-made
# secret.
module "principals" {
  source = "../../modules/principals-secret"

  project_id = var.project_id
  namespace  = var.namespace
  stack      = "pipelines"
}

locals {
  principals = module.principals.principals
}

resource "google_service_account_iam_member" "runtime_impersonator" {
  for_each = toset(nonsensitive(keys(local.principals.runtime_impersonators)))

  service_account_id = google_service_account.runtime.name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = local.principals.runtime_impersonators[each.key]
}
