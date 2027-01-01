# A dfo file, since `datacommons admin init --force` rewrites the generated
# ones. The Presentation API shares the Datasets API's runtime database user,
# which the `apis` stack declares and grants CONNECT here. It has no buckets and
# no garbage-collection identity.

variable "presentation_database_name" {
  description = "Name of the Presentation API's database inside the shared Cloud SQL instance. A separate database from `datasets`, not a second schema inside it — holds the composition, component, and draft-lease tables presentation_store.migrate applies."
  type        = string
}

# No lifecycle block: check-destroys.sh fails a plan that destroys a database.
resource "google_sql_database" "presentation" {
  name     = var.presentation_database_name
  instance = var.platform_postgres_instance_name
}

# dfo_datasets.tf explains the revoke and the connection to "postgres". The
# `apis` stack grants the runtime user CONNECT (runtime_connect).
resource "google_sql_provision_script" "presentation_revoke_public_connect" {
  project     = var.project_id
  instance    = var.platform_postgres_instance_name
  database    = "postgres"
  description = "Revokes PUBLIC's default CONNECT on the presentation database, granting it back to that database's own migrator."

  script = <<-SQL
    REVOKE CONNECT ON DATABASE "${google_sql_database.presentation.name}" FROM PUBLIC;
    GRANT CONNECT ON DATABASE "${google_sql_database.presentation.name}" TO "${google_sql_user.presentation_migrator.name}";
  SQL
}

# A separate role, since presentation_store.migrate reads the
# PRESENTATION_STORE_MIGRATOR_* variables and each database keeps a separate
# migrator.

locals {
  # A partial apply can leave the secret and the SQL user with different
  # passwords, and applying again with the same number does not repair it.
  # Increment this in a PR: after the merge, CI sends one fresh password to both
  # (dfo_datasets.tf).
  presentation_migrator_password_version = 1
}

ephemeral "random_password" "presentation_migrator" {
  length  = 32
  special = true
  # As for datasets_migrator: no character that needs escaping.
  override_special = "!$%^&*()-_=+[]{}<>"
}

resource "google_secret_manager_secret" "presentation_migrator_password" {
  secret_id = "${var.namespace}-presentation-migrator-password"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "presentation_migrator_password" {
  secret                 = google_secret_manager_secret.presentation_migrator_password.id
  secret_data_wo         = ephemeral.random_password.presentation_migrator.result
  secret_data_wo_version = local.presentation_migrator_password_version
}

resource "google_sql_user" "presentation_migrator" {
  name                = "${var.namespace}-presentation-migrator"
  instance            = var.platform_postgres_instance_name
  type                = "BUILT_IN"
  password_wo         = ephemeral.random_password.presentation_migrator.result
  password_wo_version = local.presentation_migrator_password_version

  # This user can own schema objects, so a plain DROP USER can fail. ABANDON
  # leaves it in place on a destroy.
  deletion_policy = "ABANDON"
}

output "presentation_database_name" {
  description = "Name of the Presentation API's database on the shared Cloud SQL instance."
  value       = google_sql_database.presentation.name
}

output "presentation_migrator_secret_id" {
  description = "Fully-qualified Secret Manager id (projects/.../secrets/...) of the secret holding the presentation migrator user's built-in password. No reader is granted on it by this stack. The migration runner's read access is a later decision."
  value       = google_secret_manager_secret.presentation_migrator_password.id
}

output "presentation_migrator_secret_name" {
  description = "Short Secret Manager secret_id of the presentation migrator password secret, for `gcloud secrets versions access latest --secret=<this>`."
  value       = google_secret_manager_secret.presentation_migrator_password.secret_id
}
