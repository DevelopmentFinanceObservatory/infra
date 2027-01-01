resource "google_sql_provision_script" "postgres_revoke_public_connect" {
  provider = google.sql
}

# On a new project, waits for the service activation before the account lookup.
data "google_service_account" "applier" {
  project = google_project_service.apis["sqladmin.googleapis.com"].project
}
