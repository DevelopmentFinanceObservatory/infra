terraform {
  required_version = ">= 1.11"

  backend "gcs" {
    bucket = "tf-state-v2-fin-observatory"
    prefix = "terraform/state/dfo-v2/foundation"
  }

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.41.0"
    }
  }
}

locals {
  project = "v2-fin-observatory"
  region  = "northamerica-northeast1"
}

provider "google" {
  project = local.project
  region  = local.region
}

resource "google_project_service" "required" {
  for_each = toset([
    "compute.googleapis.com",
    "secretmanager.googleapis.com",
    "iam.googleapis.com",
    "run.googleapis.com",
    "storage.googleapis.com",
    "artifactregistry.googleapis.com",
  ])
  service            = each.key
  disable_on_destroy = false
}

# These names are inputs to the shared roots. No dev or production
# identity inherits a binding. Only dfo-ai-deployer is assumable from CI, by
# the ai repository's v2 deploy through ../deploy-identity.
resource "google_service_account" "support" {
  for_each     = toset(["dfo-infra-applier", "dfo-infra-planner", "dfo-ai-deployer"])
  account_id   = each.key
  display_name = "v2 ${each.key}"
  depends_on   = [google_project_service.required]
}

# Only the SQL provider alias uses this account. The Data API authenticates
# as the calling identity, which must also be a database user.
resource "google_project_iam_member" "sql" {
  project = local.project
  member  = google_service_account.support["dfo-infra-applier"].member
  role    = "roles/cloudsql.instanceUser"
}

resource "google_artifact_registry_repository" "images" {
  repository_id = "datacommons"
  location      = local.region
  format        = "DOCKER"
  depends_on    = [google_project_service.required]
}

resource "google_artifact_registry_repository_iam_member" "writer" {
  repository = google_artifact_registry_repository.images.repository_id
  location   = local.region
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:dfo-apis-deployer@${local.project}.iam.gserviceaccount.com"
}
