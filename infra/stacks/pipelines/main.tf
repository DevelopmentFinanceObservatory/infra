terraform {
  required_version = ">= 1.5"

  required_providers {
    google = {
      # 5.22.0 introduced soft_delete_policy on google_storage_bucket, which
      # the buckets below set.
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

# One BigQuery dataset per pipeline in the format `<source>_<dataset>`
# Terraform owns the datasets but the pipelines own the tables inside them.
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

  # `terraform destroy` on a dataset that still holds tables fails.
  delete_contents_on_destroy = false

  # Datasets can't be destroyed by Terraform.
  lifecycle {
    prevent_destroy = true
  }
}

# The identity the pipelines run as. Dagster+ authenticates as prod's with a
# key minted by hand, so the key never reaches Terraform state, and developers
# impersonate dev's. The README has both steps.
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

# Ingestion syncs each bundle under ingestion/input/. The rest of the bucket
# holds the dcp workflow's own staging and outputs.
resource "google_storage_managed_folder" "ingestion_input" {
  bucket = var.ingestion_artifacts_bucket_name
  name   = "ingestion/input/"
}

resource "google_storage_managed_folder_iam_member" "runtime_ingestion_input" {
  bucket         = google_storage_managed_folder.ingestion_input.bucket
  managed_folder = google_storage_managed_folder.ingestion_input.name
  role           = "roles/storage.objectUser"
  member         = google_service_account.runtime.member
}

# readSessionUser is for the Storage Read API. The workflows roles start the
# dcp ingestion workflow and read its definition first, and the provider has
# no per-workflow IAM resource.
resource "google_project_iam_member" "runtime" {
  for_each = toset([
    "roles/bigquery.jobUser",
    "roles/bigquery.readSessionUser",
    "roles/workflows.invoker",
    "roles/workflows.viewer",
  ])

  project = var.project_id
  role    = each.key
  member  = google_service_account.runtime.member
}

# dataEditor carries bigquery.datasets.get, so dbt's list_schemas, which lists
# only the datasets the caller can get, finds these.
resource "google_bigquery_dataset_iam_member" "runtime_data_editor" {
  for_each = google_bigquery_dataset.pipelines

  dataset_id = each.value.dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = google_service_account.runtime.member
}

# dcp-tools' Workflows client asks for an unscoped token, which Google refuses
# for a key or an impersonated identity. Impersonating itself gets a scoped one.
resource "google_service_account_iam_member" "runtime_self_token_creator" {
  service_account_id = google_service_account.runtime.name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = google_service_account.runtime.member
}

# The developers who run the pipelines against this environment as the
# runtime account, read from the hand-made <namespace>-pipelines-principals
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
