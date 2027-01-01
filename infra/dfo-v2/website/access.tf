# The API's invokers (dfo-v2-apis-principals, ../apis) are the v2 testers, and
# reach this service with `gcloud run services proxy`.
module "testers" {
  source = "../../modules/principals-secret"

  project_id = var.project_id
  namespace  = var.namespace
  stack      = "apis"
}

resource "google_cloud_run_v2_service_iam_member" "website_tester_invoker" {
  for_each = toset(nonsensitive(keys(module.testers.principals.invokers)))
  project  = var.project_id
  location = var.region
  name     = module.website_service.service_name
  role     = "roles/run.invoker"
  member   = module.testers.principals.invokers[each.key]
}

# `gcloud run services proxy` reads the service first, which roles/run.invoker
# does not allow.
resource "google_cloud_run_v2_service_iam_member" "website_tester_viewer" {
  for_each = toset(nonsensitive(keys(module.testers.principals.invokers)))
  project  = var.project_id
  location = var.region
  name     = module.website_service.service_name
  role     = "roles/run.viewer"
  member   = module.testers.principals.invokers[each.key]
}

# In their own repository so the website deployer (../deploy-identity) writes
# nothing else.
resource "google_artifact_registry_repository" "website" {
  project       = var.project_id
  location      = var.region
  repository_id = "dfo-website"
  format        = "DOCKER"
  description   = "dfo-website v2 service images, writable by dfo-website-deployer only"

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

resource "google_artifact_registry_repository_iam_member" "website_deployer_writer" {
  project    = var.project_id
  location   = var.region
  repository = google_artifact_registry_repository.website.repository_id
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${data.google_service_account.website_deployer.email}"
}

output "artifact_repository" {
  description = "Artifact Registry repository the website deployer pushes to. dfo-website's AR_REPO in its v2 GitHub Environment."
  value       = google_artifact_registry_repository.website.repository_id
}
