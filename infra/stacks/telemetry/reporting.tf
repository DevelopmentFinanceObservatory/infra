# Aggregates only, with no user ids, IPs or free text. Its readers get no access
# to the datasets it is built from.
resource "google_bigquery_dataset" "reporting" {
  dataset_id  = "dfo_reporting"
  location    = local.bigquery_location
  description = "Reporting tables built from the DFO telemetry datasets by the analytics repository's scheduled dbt build, read by the team dashboard."

  depends_on = [google_project_service.apis]
}

resource "google_bigquery_dataset_access" "analytics_runner_reporting" {
  dataset_id    = google_bigquery_dataset.reporting.dataset_id
  role          = "WRITER"
  user_by_email = google_service_account.analytics["runner"].email
}

# A dataset access entry names its principal by kind, so each member string
# splits into the field its prefix selects, group: or user:.
locals {
  reporting_reader_principals = {
    for label in nonsensitive(keys(local.principals.readers)) : label => {
      member  = local.principals.readers[label]
      kind    = split(":", local.principals.readers[label])[0]
      address = split(":", local.principals.readers[label])[1]
    }
  }
}

resource "google_bigquery_dataset_access" "reporting_readers" {
  for_each = local.reporting_reader_principals

  dataset_id     = google_bigquery_dataset.reporting.dataset_id
  role           = "READER"
  group_by_email = each.value.kind == "group" ? each.value.address : null
  user_by_email  = each.value.kind == "user" ? each.value.address : null
}

# A tool call to Google's managed BigQuery MCP server, which the dashboard reads
# through, needs this role on the project. Its query needs READER above and
# roles/bigquery.jobUser (people_job_user in main.tf).
resource "google_project_iam_member" "reporting_readers_mcp_tool_user" {
  for_each = local.reporting_reader_principals

  project = var.project_id
  role    = "roles/mcp.toolUser"
  member  = each.value.member
}
