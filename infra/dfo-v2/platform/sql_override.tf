resource "google_sql_provision_script" "postgres_revoke_public_connect" {
  provider = google.sql
}

# SQL provisioning follows service activation. On a new project defer
# the account lookup until the platform prerequisites are available.
data "google_service_account" "applier" {
  project = google_project_service.apis["sqladmin.googleapis.com"].project
}
