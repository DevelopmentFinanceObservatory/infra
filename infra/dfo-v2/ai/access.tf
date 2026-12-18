# The v2 testers are the API's invokers: each member of the invokers object in
# dfo-v2-apis-principals (../apis) gets roles/run.invoker and roles/run.viewer
# on this service too, and reaches it with `gcloud run services proxy`.
module "testers" {
  source = "../../modules/principals-secret"

  project_id = var.project_id
  namespace  = var.namespace
  stack      = "apis"
}

resource "google_cloud_run_v2_service_iam_member" "ai_tester_invoker" {
  for_each = toset(nonsensitive(keys(module.testers.principals.invokers)))
  project  = var.project_id
  location = var.region
  name     = module.ai_service.service_name
  role     = "roles/run.invoker"
  member   = module.testers.principals.invokers[each.key]
}

# `gcloud run services proxy` reads the service before it proxies, which
# roles/run.invoker does not allow.
resource "google_cloud_run_v2_service_iam_member" "ai_tester_viewer" {
  for_each = toset(nonsensitive(keys(module.testers.principals.invokers)))
  project  = var.project_id
  location = var.region
  name     = module.ai_service.service_name
  role     = "roles/run.viewer"
  member   = module.testers.principals.invokers[each.key]
}

# The deployer (../deploy-identity) pushes the image to the project's
# datacommons repository (../foundation). The stack grants it the rest:
# run.developer on the service and actAs on the runtime account.
resource "google_artifact_registry_repository_iam_member" "ai_deployer_writer" {
  project    = var.project_id
  location   = var.region
  repository = "datacommons"
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${data.google_service_account.ai_deployer.email}"
}
