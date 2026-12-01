# The Data Commons workshop backend runs on Cloud Run as its own identity and
# calls this environment's private Data Commons service. The service itself is
# deployed by hand with gcloud and sits outside Terraform, so this file holds
# only what it needs from the project: the account, its three secrets and its
# secret grants. Its `roles/run.invoker` grant on the Data Commons service sits
# in dcp_access.tf with the other callers'. The account holds no project-level
# role.
resource "google_service_account" "dc_workshop_backend" {
  project      = var.project_id
  account_id   = "${var.namespace}-dc-workshop"
  display_name = "Data Commons workshop backend"
}

# Declared with no version, as the telemetry stack's hand-supplied API keys
# are: a project owner adds each value by hand with
# `gcloud secrets versions add`, and the backend reads its latest version.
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

# A Gemini key used by the workshop alone, so a quota set on that key bounds
# the workshop's spend at the provider without throttling other services.
resource "google_secret_manager_secret" "dc_workshop_gemini_api_key" {
  secret_id = "${var.namespace}-dc-workshop-gemini-api-key"

  replication {
    auto {}
  }
}

# Each grant is scoped to one secret.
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
