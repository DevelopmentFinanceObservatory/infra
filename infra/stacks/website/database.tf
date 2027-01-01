# ADK agent sessions live in the ai stack's tenant database, because ADK creates
# its own tables over whatever connection it gets, and the website runtime
# should have DML only.

locals {
  website_runtime_member = "serviceAccount:${module.website_service.runtime_service_account_email}"
}

resource "google_sql_database" "website" {
  name     = "website${local.tier_suffix}"
  instance = var.platform_postgres_instance_name
}

# Named from the module output, so the role depends on the service account:
# Cloud SQL rejects an IAM user whose backing account does not exist.
#
# Do not simply rename a runtime service account: a rename creates a new Cloud
# SQL role, while table and sequence ACLs and future default grants stay with
# the old one. It needs a separate, live-tested rotation.
resource "google_sql_user" "website_runtime" {
  name     = trimsuffix(module.website_service.runtime_service_account_email, ".gserviceaccount.com")
  instance = var.platform_postgres_instance_name
  type     = "CLOUD_IAM_SERVICE_ACCOUNT"

  deletion_policy = "ABANDON"
}

# The instance authorises per project, so there is no finer grain.
resource "google_project_iam_member" "website_cloudsql_client" {
  project = var.project_id
  role    = "roles/cloudsql.client"
  member  = local.website_runtime_member
}

# roles/cloudsql.instanceUser would include cloudsql.instances.executeSql, the
# Data API permission that bypasses the PSC boundary, and the website service is
# public and unauthenticated. The apis stack has its own copy of this role, so
# neither stack's teardown can break the other's logins.
resource "google_project_iam_custom_role" "cloudsql_login_only" {
  project     = var.project_id
  role_id     = var.cloudsql_login_role_id
  title       = "Cloud SQL IAM login without Data API execute (website)"
  description = "cloudsql.instances.login and cloudsql.instances.get, without cloudsql.instances.executeSql."
  permissions = [
    "cloudsql.instances.login",
    "cloudsql.instances.get",
  ]
}

resource "google_project_iam_member" "website_cloudsql_login" {
  project = var.project_id
  role    = google_project_iam_custom_role.cloudsql_login_only.id
  member  = local.website_runtime_member
}

# A Job's target database is only an env var its container reads, so the
# separate identity is the isolation boundary. An IAM service account starts
# with no privileges. A BUILT_IN user would get instance-wide cloudsqlsuperuser.
#
# The migrator needs CREATE on the database as well as on the schema:
# drizzle-orm's migrate() always issues CREATE SCHEMA IF NOT EXISTS, and
# Postgres checks database CREATE before it checks that the schema exists.
#
# The default privileges for tables and sequences in
# db/migrations/0000_bootstrap_grants.sql reach IN SCHEMA public only, so a
# migration that adds a schema needs its own default-privileges grant, or the
# runtime user gets nothing on its tables. That migration's revoke of routine
# execute from PUBLIC covers every schema.
resource "google_service_account" "website_migrator" {
  account_id   = "${var.namespace}-website${local.tier_suffix_short}-migrator"
  display_name = "Website database migrator (${var.tier})"
}

resource "google_sql_user" "website_migrator" {
  name     = trimsuffix(google_service_account.website_migrator.email, ".gserviceaccount.com")
  instance = var.platform_postgres_instance_name
  type     = "CLOUD_IAM_SERVICE_ACCOUNT"

  deletion_policy = "ABANDON"
}

# Without roles/cloudsql.client, whose cloudsql.instances.connect lets the
# connector fetch instance metadata and a certificate, the migrator fails before
# it reaches the database.
resource "google_project_iam_member" "website_migrator_cloudsql_client" {
  project = var.project_id
  role    = "roles/cloudsql.client"
  member  = "serviceAccount:${google_service_account.website_migrator.email}"
}

resource "google_project_iam_member" "website_migrator_cloudsql_login" {
  project = var.project_id
  role    = google_project_iam_custom_role.cloudsql_login_only.id
  member  = "serviceAccount:${google_service_account.website_migrator.email}"
}

# GRANT before REVOKE, so that a partial failure locks nobody out, as in the
# platform stack's postgres_revoke_public_connect. The script connects to
# `postgres`, because a session that depended on the grant the script revokes
# could not get back in on a re-run.
resource "google_sql_provision_script" "website_db_acl" {
  project     = var.project_id
  instance    = var.platform_postgres_instance_name
  database    = "postgres"
  description = "Grants CONNECT on the ${google_sql_database.website.name} database to the ${var.tier} runtime user and the ${var.tier} migrator, CREATE on the database to the ${var.tier} migrator, then revokes PUBLIC's default CONNECT."

  script = <<-SQL
    GRANT CONNECT ON DATABASE "${google_sql_database.website.name}" TO "${google_sql_user.website_runtime.name}";
    GRANT CONNECT ON DATABASE "${google_sql_database.website.name}" TO "${google_sql_user.website_migrator.name}";
    GRANT CREATE ON DATABASE "${google_sql_database.website.name}" TO "${google_sql_user.website_migrator.name}";
    REVOKE CONNECT ON DATABASE "${google_sql_database.website.name}" FROM PUBLIC;
  SQL
}

# CREATE and USAGE ON SCHEMA are per-database privileges, so this script
# connects to the website database itself. The applier needs no new grant: the
# database is owned by cloudsqlsuperuser, which the applier has, and that
# membership makes it pg_database_owner here.
#
# The migrator cannot grant USAGE: it has neither ownership nor grant option, so
# its GRANT only raises `WARNING: no privileges were granted for "public"`. Both
# roles get USAGE explicitly, so a later tightening of PUBLIC's default cuts off
# neither.
resource "google_sql_provision_script" "website_db_schema_grant" {
  project     = var.project_id
  instance    = var.platform_postgres_instance_name
  database    = google_sql_database.website.name
  description = "Grants the ${var.tier} migrator CREATE on the public schema of the ${google_sql_database.website.name} database, and USAGE on that schema to both the ${var.tier} migrator and the ${var.tier} runtime user."

  script = <<-SQL
    GRANT CREATE ON SCHEMA public TO "${google_sql_user.website_migrator.name}";
    GRANT USAGE ON SCHEMA public TO "${google_sql_user.website_migrator.name}";
    GRANT USAGE ON SCHEMA public TO "${google_sql_user.website_runtime.name}";
  SQL
}
