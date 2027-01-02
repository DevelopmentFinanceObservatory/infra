# The `dcp` stack declares the buckets and the databases. A grant sits with the
# identity it empowers, so the runtime account's grants are here.

# No delete: only the garbage-collection account (`dcp`, pinned bucket) and the
# takedown Job's account (datasets_takedown_job.tf, both buckets) can delete.
resource "google_storage_bucket_iam_member" "datasets_working_creator" {
  bucket = var.datasets_working_bucket_name
  role   = "roles/storage.objectCreator"
  member = "serviceAccount:${module.apis_service.runtime_service_account_email}"
}

resource "google_storage_bucket_iam_member" "datasets_working_viewer" {
  bucket = var.datasets_working_bucket_name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${module.apis_service.runtime_service_account_email}"
}

resource "google_storage_bucket_iam_member" "datasets_pinned_creator" {
  bucket = var.datasets_pinned_bucket_name
  role   = "roles/storage.objectCreator"
  member = "serviceAccount:${module.apis_service.runtime_service_account_email}"
}

resource "google_storage_bucket_iam_member" "datasets_pinned_viewer" {
  bucket = var.datasets_pinned_bucket_name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${module.apis_service.runtime_service_account_email}"
}

# A Cloud Run account has no private key, so V4 signed URLs go through IAM
# signBlob, which needs this role on the account itself. A signed URL lasts at
# most 7 days, which also limits the API's TTL for them.
# The email comes from the module's output, since the module cuts the account id
# to 30 characters.
resource "google_service_account_iam_member" "datasets_token_creator" {
  service_account_id = "projects/${var.project_id}/serviceAccounts/${module.apis_service.runtime_service_account_email}"
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "serviceAccount:${module.apis_service.runtime_service_account_email}"
}

# Project-scoped, since the instance authorises per project (platform's
# allowed_consumer_projects). Grant no cloudsql.editor and no cloudsql.admin.
resource "google_project_iam_member" "datasets_cloudsql_client" {
  project = var.project_id
  role    = "roles/cloudsql.client"
  member  = "serviceAccount:${module.apis_service.runtime_service_account_email}"
}

# roles/cloudsql.instanceUser also has cloudsql.instances.executeSql, which runs
# any SQL through the Admin API and so bypasses the PSC network. This service
# reads untrusted input into an LLM client, so this role leaves it out.
resource "google_project_iam_custom_role" "cloudsql_login_only" {
  project     = var.project_id
  role_id     = var.cloudsql_login_role_id
  title       = "Cloud SQL IAM login without Data API execute"
  description = "cloudsql.instances.login and cloudsql.instances.get, without cloudsql.instances.executeSql."
  permissions = [
    "cloudsql.instances.login",
    "cloudsql.instances.get",
  ]
}

resource "google_project_iam_member" "datasets_cloudsql_instance_user" {
  project = var.project_id
  role    = google_project_iam_custom_role.cloudsql_login_only.id
  member  = "serviceAccount:${module.apis_service.runtime_service_account_email}"
}

# Cloud SQL's username is the account's email without ".gserviceaccount.com",
# since the full email is too long for Postgres. Migrations grant this user
# privileges, so a plain DROP USER can fail. ABANDON leaves it in place on a
# destroy.
resource "google_sql_user" "datasets_runtime" {
  name     = trimsuffix(module.apis_service.runtime_service_account_email, ".gserviceaccount.com")
  instance = var.platform_postgres_instance_name
  type     = "CLOUD_IAM_SERVICE_ACCOUNT"

  deletion_policy = "ABANDON"
}

# `dcp` creates both databases and revokes PUBLIC's CONNECT, so it applies
# before this stack on an empty project. Its revoke leaves this grant in place.
# The datasets worker's user inherits the grant as a member of this role. The
# script connects to "postgres" so that its session does not depend on a grant
# the scripts edit.
resource "google_sql_provision_script" "runtime_connect" {
  project     = var.project_id
  instance    = var.platform_postgres_instance_name
  database    = "postgres"
  description = "Grants the apis runtime user CONNECT on the datasets and presentation databases."

  script = <<-SQL
    GRANT CONNECT ON DATABASE "${var.datasets_database_name}" TO "${google_sql_user.datasets_runtime.name}";
    GRANT CONNECT ON DATABASE "${var.presentation_database_name}" TO "${google_sql_user.datasets_runtime.name}";
  SQL
}

output "datasets_runtime_db_user" {
  description = "Cloud SQL username of the runtime, IAM-authenticated database user (DML only, granted by the owning repo's migrations, not by this stack)."
  value       = google_sql_user.datasets_runtime.name
}

# Separate from the runtime identity, which reads untrusted input into an LLM
# client. The migrator user is BUILT_IN, and Cloud SQL gives BUILT_IN users
# cloudsqlsuperuser, which reaches every database on the instance.
resource "google_service_account" "datasets_migration_runner" {
  project      = var.project_id
  account_id   = "${var.namespace}-migration-runner"
  display_name = "Datasets API Cloud SQL migration runner"
}

# The runner logs in with this password over TCP at the PSC endpoint, so it
# needs no Cloud SQL IAM role and no google_sql_user.
resource "google_secret_manager_secret_iam_member" "datasets_migrator_secret_reader" {
  secret_id = var.datasets_migrator_secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.datasets_migration_runner.email}"
}

# Without actAs, a deploy can create the Job but cannot attach this identity.
resource "google_service_account_iam_member" "datasets_migration_runner_deployer_act_as" {
  service_account_id = google_service_account.datasets_migration_runner.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${data.google_service_account.apis_deployer.email}"
}

output "datasets_migration_runner_service_account_email" {
  description = "Email of the dedicated migration-runner service account. It holds no Cloud SQL IAM role: it authenticates to Postgres as the BUILT_IN migrator user over the PSC network path, not through the Cloud SQL connector."
  value       = google_service_account.datasets_migration_runner.email
}
