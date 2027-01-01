# `datacommons admin init --force` rewrites main.tf, variables.tf, outputs.tf,
# terraform.tfvars, backend.tf and README.md, so DFO resources, variables and
# outputs go in dfo files (dfo.README.md). The access of the Datasets API's
# serving identity is in the `apis` stack, next to that identity.

# For the write-only arguments, a feature of Terraform and not of a provider.
terraform {
  required_version = ">= 1.11"
}

variable "datasets_working_bucket_name" {
  description = "Name of the GCS bucket the Datasets API writes to while a dataset build is in progress. Objects here are transient (content-addressed by digest, superseded by every re-run) and are deleted automatically after a short retention window — see the lifecycle_rule on the bucket resource below."
  type        = string
}

variable "datasets_pinned_bucket_name" {
  description = "Name of the GCS bucket that holds published dataset artifacts referenced by digest. Objects here are permanent until reclaimed by a future quarterly garbage-collection job that walks references elsewhere in the system; nothing here deletes them on a timer."
  type        = string
}

variable "platform_postgres_instance_name" {
  description = "Name of the shared Cloud SQL instance from the `platform` stack, e.g. \"dfo-dev-platform-postgres\". A plain value copied from that stack's `instance_name` output into dfo.auto.tfvars, not read via terraform_remote_state, so this stack's plan never depends on platform having applied. A database resource only needs the instance name, which is why it lives in this stack rather than platform's."
  type        = string
}

variable "platform_postgres_connection_name" {
  description = "Cloud SQL connection name (project:region:instance) of the shared instance from the `platform` stack, copied from that stack's `connection_name` output. Published again below as a dcp output so whoever runs the datasets migrations has it without cross-referencing the platform stack."
  type        = string
}

variable "datasets_database_name" {
  description = "Name of the Datasets API's database inside the shared Cloud SQL instance. Holds the spec registry, version records, artifact inventory, reference rows, revocation state and the append-only audit log."
  type        = string
}

# A build's output is deleted 31 days after its creation, a day after the
# longest-lived dataset version that names it expires. Nothing here is worth
# recovering, so soft delete is off and costs nothing.
resource "google_storage_bucket" "datasets_working" {
  name     = var.datasets_working_bucket_name
  location = var.region

  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  versioning {
    enabled = false
  }
  force_destroy = false

  lifecycle_rule {
    condition {
      age = 31
    }
    action {
      type = "Delete"
    }
  }

  # staging/ has uploads that are copied to their digest name and never read
  # again. The runtime identities cannot delete, so this rule is the only
  # cleanup. One day is the shortest age GCS supports.
  lifecycle_rule {
    condition {
      age            = 1
      matches_prefix = ["staging/"]
    }
    action {
      type = "Delete"
    }
  }

  soft_delete_policy {
    retention_duration_seconds = 0
  }

  # Any page may read a file it has a signed URL for. The API redirects to that
  # URL, and after a redirect to another origin the browser sends `Origin:
  # null`, so a list of origins would not match. Without a signature the bucket
  # stays private.
  cors {
    origin          = ["*"]
    method          = ["GET"]
    response_header = ["Content-Type", "Content-Length", "Content-Range", "Content-Disposition", "ETag"]
    max_age_seconds = 3600
  }

  lifecycle {
    prevent_destroy = true
  }
}

# No age rule: objects live until a garbage-collection job, which does not exist
# yet, removes those that nothing references. Soft delete has its maximum of 90
# days as a safety net behind that job.
resource "google_storage_bucket" "datasets_pinned" {
  name     = var.datasets_pinned_bucket_name
  location = var.region

  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  versioning {
    enabled = false
  }
  force_destroy = false

  soft_delete_policy {
    retention_duration_seconds = 7776000 # 90 days
  }

  cors {
    origin          = ["*"]
    method          = ["GET"]
    response_header = ["Content-Type", "Content-Length", "Content-Range", "Content-Disposition", "ETag"]
    max_age_seconds = 3600
  }

  lifecycle {
    prevent_destroy = true
  }
}

# Separate from the serving identity, which only creates and reads. Besides this
# one, only the takedown Job's account (`apis` stack, while
# DFO_TAKEDOWN_COMPONENTS is on) can delete a pinned object. This account's
# database user, below, reads which objects are still referenced.
resource "google_service_account" "datasets_gc" {
  account_id   = "${var.namespace}-dc-datasets-gc-sa"
  display_name = "Datasets API garbage-collection service account"
}

resource "google_storage_bucket_iam_member" "datasets_pinned_gc_admin" {
  bucket = google_storage_bucket.datasets_pinned.name
  role   = "roles/storage.objectAdmin"
  member = "serviceAccount:${google_service_account.datasets_gc.email}"
}

# No lifecycle block: check-destroys.sh fails a plan that destroys a database.
resource "google_sql_database" "datasets" {
  name     = var.datasets_database_name
  instance = var.platform_postgres_instance_name
}

# A new Postgres database grants CONNECT to PUBLIC, so every role on the shared
# instance could connect. Revoking it on `template1` does not help, since CREATE
# DATABASE does not copy that ACL, so every database needs its own revoke.
# The script connects to "postgres", where the `platform` stack grants the
# applier CONNECT. A session on "datasets" would depend on the PUBLIC grant that
# this script removes, and a re-run could not connect.
# The `apis` stack grants the runtime roles CONNECT (runtime_connect), so this
# stack applies first on an empty project. The revoke leaves that grant in
# place. The applier can run this on a database it does not own through the
# `cloudsqlsuperuser` role that the `platform` stack gives it.
resource "google_sql_provision_script" "datasets_revoke_public_connect" {
  project     = var.project_id
  instance    = var.platform_postgres_instance_name
  database    = "postgres"
  description = "Revokes PUBLIC's default CONNECT on the datasets database, granting it back to that database's own migrator and garbage-collection roles."

  script = <<-SQL
    REVOKE CONNECT ON DATABASE "${google_sql_database.datasets.name}" FROM PUBLIC;
    GRANT CONNECT ON DATABASE "${google_sql_database.datasets.name}" TO "${google_sql_user.datasets_migrator.name}";
    GRANT CONNECT ON DATABASE "${google_sql_database.datasets.name}" TO "${google_sql_user.datasets_gc.name}";
  SQL
}

# This stack grants the migrator nothing but CONNECT. Its DDL grants are in
# dfo-apis's migrations.

# The password is ephemeral, so it is never in the state, and it reaches the SQL
# user and the secret only when the version number changes. A partial apply can
# write one of the two and fail on the other. Applying again with the same
# number sends a fresh password to the failed one alone, and the two then
# differ. To repair that, increment `datasets_migrator_password_version` in a
# PR: after the merge, CI sends one fresh password to both.
locals {
  datasets_migrator_password_version = 1
}

ephemeral "random_password" "datasets_migrator" {
  length  = 32
  special = true
  # Leaves out "@", "#", ":" and "?", which need escaping in a connection string
  # or a shell argument.
  override_special = "!$%^&*()-_=+[]{}<>"
}

# No prevent_destroy: check-destroys.sh guards secrets, and the password can be
# generated again.
resource "google_secret_manager_secret" "datasets_migrator_password" {
  secret_id = "${var.namespace}-datasets-migrator-password"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "datasets_migrator_password" {
  secret                 = google_secret_manager_secret.datasets_migrator_password.id
  secret_data_wo         = ephemeral.random_password.datasets_migrator.result
  secret_data_wo_version = local.datasets_migrator_password_version
}

resource "google_sql_user" "datasets_migrator" {
  name                = "${var.namespace}-datasets-migrator"
  instance            = var.platform_postgres_instance_name
  type                = "BUILT_IN"
  password_wo         = ephemeral.random_password.datasets_migrator.result
  password_wo_version = local.datasets_migrator_password_version

  # This user can own schema objects, so a plain DROP USER can fail. ABANDON
  # leaves it in place on a destroy.
  deletion_policy = "ABANDON"
}

# The name comes from the account resource, since Cloud SQL rejects an IAM user
# whose account does not exist yet. It gets no `database_roles`, as the account
# can already delete every object in the pinned bucket.
resource "google_sql_user" "datasets_gc" {
  name     = trimsuffix(google_service_account.datasets_gc.email, ".gserviceaccount.com")
  instance = var.platform_postgres_instance_name
  type     = "CLOUD_IAM_SERVICE_ACCOUNT"

  # A dfo-apis migration grants this user privileges, and Postgres refuses to
  # drop a role that has any. ABANDON leaves it in place on a destroy.
  deletion_policy = "ABANDON"
}

output "datasets_working_bucket_name" {
  description = "Name of the Datasets API working bucket, for the service's environment configuration."
  value       = google_storage_bucket.datasets_working.name
}

output "datasets_pinned_bucket_name" {
  description = "Name of the Datasets API pinned bucket, for the service's environment configuration."
  value       = google_storage_bucket.datasets_pinned.name
}

output "datasets_gc_service_account_email" {
  description = "Email of the Datasets API garbage-collection service account, for the scheduled garbage-collection job to run as."
  value       = google_service_account.datasets_gc.email
}

output "datasets_gc_db_user" {
  description = "Cloud SQL username of the garbage-collection identity's IAM-authenticated database user. It holds CONNECT on the datasets database and nothing else. Schema and table privileges are granted by the owning repo's migrations, which need this value."
  value       = google_sql_user.datasets_gc.name
}

output "datasets_database_name" {
  description = "Name of the Datasets API's database on the shared Cloud SQL instance."
  value       = google_sql_database.datasets.name
}

output "datasets_instance_connection_name" {
  description = "Cloud SQL connection name (project:region:instance) of the shared instance the datasets database lives on."
  value       = var.platform_postgres_connection_name
}

output "datasets_migrator_secret_id" {
  description = "Fully-qualified Secret Manager id (projects/.../secrets/...) of the secret holding the migrator user's built-in password. No reader is granted on it by this stack. The migration runner's read access is a later decision."
  value       = google_secret_manager_secret.datasets_migrator_password.id
}

output "datasets_migrator_secret_name" {
  description = "Short Secret Manager secret_id of the migrator password secret, for `gcloud secrets versions access latest --secret=<this>`."
  value       = google_secret_manager_secret.datasets_migrator_password.secret_id
}
