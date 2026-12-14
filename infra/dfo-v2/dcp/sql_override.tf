resource "google_sql_provision_script" "datasets_revoke_public_connect" {
  provider = google.sql
}

resource "google_sql_provision_script" "presentation_revoke_public_connect" {
  provider = google.sql
}
