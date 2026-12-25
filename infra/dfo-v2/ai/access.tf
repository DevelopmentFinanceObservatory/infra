# The ai service's images, in their own repository so the ai deployer
# (../deploy-identity) writes nothing else. The project's datacommons
# repository (../foundation) holds the API's images, and this deployer has no
# grant there. The stack grants the deployer the rest: run.developer on the
# service and the maintenance Jobs, and actAs on the runtime account.
resource "google_artifact_registry_repository" "ai" {
  project       = var.project_id
  location      = var.region
  repository_id = "dfo-ai"
  format        = "DOCKER"
  description   = "dfo-ai v2 service images, writable by dfo-ai-deployer only"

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

resource "google_artifact_registry_repository_iam_member" "ai_deployer_writer" {
  project    = var.project_id
  location   = var.region
  repository = google_artifact_registry_repository.ai.repository_id
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${data.google_service_account.ai_deployer.email}"
}

output "artifact_repository" {
  description = "Artifact Registry repository the ai deployer pushes to. dfo-ai's AR_REPO in its v2 GitHub Environment."
  value       = google_artifact_registry_repository.ai.repository_id
}
