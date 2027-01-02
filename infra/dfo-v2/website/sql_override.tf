resource "google_sql_provision_script" "website_db_acl" {
  provider = google.sql
}

resource "google_sql_provision_script" "website_db_schema_grant" {
  provider = google.sql
}

resource "google_sql_provision_script" "website_export_reader" {
  provider = google.sql
}

resource "google_sql_provision_script" "website_export_reader_schema" {
  provider = google.sql
}
