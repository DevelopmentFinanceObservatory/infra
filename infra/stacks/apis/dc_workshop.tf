# `just deploy-backend` in the dc-workshop repository deploys the service
# dc-workshop-backend by hand, outside Terraform. This file has only what it
# needs from the project. The account has no project-level role.
resource "google_service_account" "dc_workshop_backend" {
  project      = var.project_id
  account_id   = "${var.namespace}-dc-workshop"
  display_name = "Data Commons workshop backend"
}

# Created with no version. A project owner adds each value with `gcloud secrets
# versions add`, and the backend reads the latest.
resource "google_secret_manager_secret" "dc_workshop_passcode" {
  secret_id = "${var.namespace}-dc-workshop-passcode"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret" "dc_workshop_dfo_api_key" {
  secret_id = "${var.namespace}-dc-workshop-dfo-api-key"

  replication {
    auto {}
  }
}

# Gemini limits requests and tokens per Google Cloud project, so only a key from
# a project that the workshop alone uses has a separate quota.
resource "google_secret_manager_secret" "dc_workshop_gemini_api_key" {
  secret_id = "${var.namespace}-dc-workshop-gemini-api-key"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_iam_member" "dc_workshop_passcode_accessor" {
  secret_id = google_secret_manager_secret.dc_workshop_passcode.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.dc_workshop_backend.member
}

resource "google_secret_manager_secret_iam_member" "dc_workshop_dfo_api_key_accessor" {
  secret_id = google_secret_manager_secret.dc_workshop_dfo_api_key.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.dc_workshop_backend.member
}

resource "google_secret_manager_secret_iam_member" "dc_workshop_gemini_api_key_accessor" {
  secret_id = google_secret_manager_secret.dc_workshop_gemini_api_key.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.dc_workshop_backend.member
}

output "dc_workshop_service_account_email" {
  description = "Email of the Data Commons workshop backend's service account. Pass it to `gcloud run deploy --service-account` when deploying the backend."
  value       = google_service_account.dc_workshop_backend.email
}

output "dc_workshop_passcode_secret_id" {
  description = "Secret Manager id of the workshop passcode. Holds no version until one is added by hand."
  value       = google_secret_manager_secret.dc_workshop_passcode.secret_id
}

output "dc_workshop_dfo_api_key_secret_id" {
  description = "Secret Manager id of the workshop backend's DFO API key. Holds no version until one is added by hand."
  value       = google_secret_manager_secret.dc_workshop_dfo_api_key.secret_id
}

output "dc_workshop_gemini_api_key_secret_id" {
  description = "Secret Manager id of the workshop backend's own Gemini API key. Holds no version until one is added by hand."
  value       = google_secret_manager_secret.dc_workshop_gemini_api_key.secret_id
}

# Ten versions stay for a Cloud Run rollback.
resource "google_artifact_registry_repository" "dc_workshop" {
  location      = var.region
  repository_id = "dc-workshop"
  format        = "DOCKER"
  description   = "Data Commons workshop backend images"

  cleanup_policy_dry_run = false

  cleanup_policies {
    id     = "keep-recent"
    action = "KEEP"
    most_recent_versions {
      keep_count = 10
    }
  }

  cleanup_policies {
    id     = "delete-stale"
    action = "DELETE"
    condition {
      older_than = "2592000s"
      tag_state  = "TAGGED"
    }
  }
}

resource "google_cloud_run_v2_service_iam_member" "dc_invoker_dc_workshop_backend" {
  project  = var.project_id
  location = var.region
  name     = var.datacommons_service_name
  role     = "roles/run.invoker"
  member   = google_service_account.dc_workshop_backend.member
}
