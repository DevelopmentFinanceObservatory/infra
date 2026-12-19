resource "google_sql_provision_script" "ai_sessions_revoke_public_connect" {
  provider = google.sql
}

resource "google_sql_provision_script" "ai_sessions_schema_grant" {
  provider = google.sql
}
