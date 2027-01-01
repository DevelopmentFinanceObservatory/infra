# ADK's `DatabaseSessionService` keeps every conversation here, so replacing an
# instance loses none. ADK owns the schema and creates its tables as the runtime
# user. One identity for both is safe because nothing else is in this database.

resource "google_sql_database" "ai_sessions" {
  name     = "ai-sessions"
  instance = var.platform_postgres_instance_name
}

# An IAM user, since a `BUILT_IN` one gets `cloudsqlsuperuser` on the whole
# instance, and this service is public and reads untrusted input into an LLM
# client. Cloud SQL's username is the account's email without
# ".gserviceaccount.com", since the full email is too long for Postgres.
resource "google_sql_user" "ai_sessions_runtime" {
  name     = trimsuffix(module.ai_service.runtime_service_account_email, ".gserviceaccount.com")
  instance = var.platform_postgres_instance_name
  type     = "CLOUD_IAM_SERVICE_ACCOUNT"

  # This user owns the tables that ADK creates, so a plain DROP USER can fail.
  # ABANDON leaves it in place on a destroy.
  deletion_policy = "ABANDON"
}

# Project-scoped, since the instance authorises per project (platform's
# allowed_consumer_projects). Grant no cloudsql.editor and no cloudsql.admin.
resource "google_project_iam_member" "ai_cloudsql_client" {
  project = var.project_id
  role    = "roles/cloudsql.client"
  member  = "serviceAccount:${module.ai_service.runtime_service_account_email}"
}

# roles/cloudsql.instanceUser also has cloudsql.instances.executeSql, which runs
# any SQL through the Admin API and so bypasses the PSC network. This service is
# public and reads untrusted input, so this role leaves it out. The `apis` and
# `website` stacks have copies, so that no stack's teardown breaks another's
# logins.
resource "google_project_iam_custom_role" "cloudsql_login_only" {
  project     = var.project_id
  role_id     = var.cloudsql_login_role_id
  title       = "Cloud SQL IAM login without Data API execute (ai)"
  description = "cloudsql.instances.login and cloudsql.instances.get, without cloudsql.instances.executeSql."
  permissions = [
    "cloudsql.instances.login",
    "cloudsql.instances.get",
  ]
}

resource "google_project_iam_member" "ai_cloudsql_login" {
  project = var.project_id
  role    = google_project_iam_custom_role.cloudsql_login_only.id
  member  = "serviceAccount:${module.ai_service.runtime_service_account_email}"
}

# A new Postgres database grants CONNECT to PUBLIC, so every role on the shared
# instance could connect. The script connects to "postgres", where the platform
# stack grants the applier CONNECT, so a re-run works after PUBLIC has lost
# CONNECT here. GRANT runs before REVOKE, so a partial failure locks nobody out.
resource "google_sql_provision_script" "ai_sessions_revoke_public_connect" {
  project     = var.project_id
  instance    = var.platform_postgres_instance_name
  database    = "postgres"
  description = "Grants CONNECT on the ai-sessions database to the runtime user, then revokes PUBLIC's default CONNECT."

  script = <<-SQL
    GRANT CONNECT ON DATABASE "${google_sql_database.ai_sessions.name}" TO "${google_sql_user.ai_sessions_runtime.name}";
    REVOKE CONNECT ON DATABASE "${google_sql_database.ai_sessions.name}" FROM PUBLIC;
  SQL
}

# ADK runs `create_all` on every startup, and Postgres gives PUBLIC no CREATE on
# the public schema. USAGE is explicit, so that tightening PUBLIC's privileges
# does not cut this user off. The applier needs no further grant:
# `cloudsqlsuperuser` owns the database, and its members may grant on the public
# schema.
resource "google_sql_provision_script" "ai_sessions_schema_grant" {
  project     = var.project_id
  instance    = var.platform_postgres_instance_name
  database    = google_sql_database.ai_sessions.name
  description = "Grants the runtime user USAGE and CREATE on the public schema of the ai-sessions database, so ADK's own create_all can build its tables there."

  script = <<-SQL
    GRANT USAGE ON SCHEMA public TO "${google_sql_user.ai_sessions_runtime.name}";
    GRANT CREATE ON SCHEMA public TO "${google_sql_user.ai_sessions_runtime.name}";
  SQL
}
