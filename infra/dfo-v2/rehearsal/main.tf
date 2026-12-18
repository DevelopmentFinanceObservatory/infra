terraform {
  required_version = ">= 1.11"

  backend "gcs" {
    bucket = "tf-state-v2-fin-observatory"
    prefix = "terraform/state/rehearsal"
  }

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.41.0"
    }
  }
}

locals {
  project        = "v2-fin-observatory"
  project_number = "950587840944"
  region         = "northamerica-northeast1"
  repository_id  = "1401633649"
  ref            = "refs/heads/v2"
  workflow       = "DevelopmentFinanceObservatory/apis/.github/workflows/rehearsal.yml"
  pool           = "projects/${local.project_number}/locations/global/workloadIdentityPools/${google_iam_workload_identity_pool.github.workload_identity_pool_id}"
}

provider "google" {
  project = local.project
  region  = local.region
}

variable "bootstrap_image" {
  description = "Initial apis image digest. Leave unset only while creating the empty Docker repository."
  type        = string
  default     = null

  validation {
    condition     = var.bootstrap_image == null || can(regex("^northamerica-northeast1-docker[.]pkg[.]dev/v2-fin-observatory/rehearsal/apis@sha256:[0-9a-f]{64}$", var.bootstrap_image))
    error_message = "Use an apis image pinned by digest in this project's rehearsal repository."
  }
}

resource "google_artifact_registry_repository" "rehearsal" {
  location      = local.region
  repository_id = "rehearsal"
  format        = "DOCKER"
}

# The fixture process needs no application credentials or project roles.
resource "google_service_account" "runtime" {
  account_id   = "rehearsal-runtime"
  display_name = "DFO v2 isolated fixture runner"
}

resource "google_service_account" "deployer" {
  account_id   = "rehearsal-deploy"
  display_name = "DFO v2 rehearsal image deployer"
}

resource "google_iam_workload_identity_pool" "github" {
  workload_identity_pool_id = "github-rehearsal"
  display_name              = "DFO v2 rehearsal"
}

resource "google_iam_workload_identity_pool_provider" "apis" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "apis"

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }

  attribute_mapping = {
    "google.subject"          = "assertion.sub"
    "attribute.repository_id" = "assertion.repository_id"
  }
  attribute_condition = join(" && ", [
    "assertion.repository_id == '${local.repository_id}'",
    "assertion.ref == '${local.ref}'",
    "assertion.event_name == 'push'",
    "assertion.workflow_ref == '${local.workflow}@${local.ref}'",
  ])
}

resource "google_service_account_iam_member" "ci" {
  service_account_id = google_service_account.deployer.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${local.pool}/attribute.repository_id/${local.repository_id}"

  depends_on = [google_iam_workload_identity_pool_provider.apis]
}

resource "google_artifact_registry_repository_iam_member" "writer" {
  location   = local.region
  repository = google_artifact_registry_repository.rehearsal.repository_id
  role       = "roles/artifactregistry.writer"
  member     = google_service_account.deployer.member
}

resource "google_service_account_iam_member" "attach_runtime" {
  service_account_id = google_service_account.runtime.name
  role               = "roles/iam.serviceAccountUser"
  member             = google_service_account.deployer.member
}

resource "google_cloud_run_v2_job" "rehearsal" {
  count    = var.bootstrap_image == null ? 0 : 1
  name     = "v2-rehearsal"
  location = local.region

  template {
    task_count  = 1
    parallelism = 1
    template {
      service_account = google_service_account.runtime.email
      max_retries     = 0
      timeout         = "900s"
      containers {
        image = var.bootstrap_image
        resources {
          limits = {
            cpu    = "4"
            memory = "8Gi"
          }
        }
      }
    }
  }

  lifecycle {
    # Omitting bootstrap_image on a later apply must not delete the job.
    prevent_destroy = true
    # CI selects the digest for each subsequent run.
    ignore_changes = [template[0].template[0].containers[0].image]
  }
}

# Developer includes executing a job. Keep the grant on this job alone.
resource "google_cloud_run_v2_job_iam_member" "deployer" {
  count    = var.bootstrap_image == null ? 0 : 1
  location = local.region
  name     = google_cloud_run_v2_job.rehearsal[0].name
  role     = "roles/run.developer"
  member   = google_service_account.deployer.member
}

output "workload_identity_provider" {
  value = "${local.pool}/providers/${google_iam_workload_identity_pool_provider.apis.workload_identity_pool_provider_id}"
}

output "service_account" {
  value = google_service_account.deployer.email
}
