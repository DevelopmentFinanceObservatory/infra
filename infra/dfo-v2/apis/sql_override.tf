resource "google_sql_provision_script" "runtime_connect" {
  provider = google.sql
}

resource "google_sql_provision_script" "datasets_reference_gate_read" {
  provider = google.sql
}
