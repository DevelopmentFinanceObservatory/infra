mock_provider "google" {
  mock_data "google_secret_manager_secret_version" {
    defaults = { secret_data = "{\"alerts\":{\"oncall\":\"oncall@example.invalid\"},\"analytics_developers\":{},\"readers\":{}}" }
  }
  mock_data "google_project" {
    defaults = { number = "533754688761" }
  }
  mock_data "google_monitoring_notification_channel" {
    defaults = { name = "projects/prod-fin-observatory/notificationChannels/123456" }
  }
}
mock_provider "time" {}

run "permanent_bytes_alert" {
  command = plan

  assert {
    condition = (
      google_monitoring_alert_policy.permanent_bytes_over_budget.severity == "WARNING" &&
      google_monitoring_alert_policy.permanent_bytes_over_budget.notification_channels[0] == "projects/prod-fin-observatory/notificationChannels/123456" &&
      strcontains(google_monitoring_alert_policy.permanent_bytes_over_budget.conditions[0].condition_matched_log[0].filter, "jsonPayload.message=\"permanent_bytes_over_budget\"") &&
      strcontains(google_monitoring_alert_policy.permanent_bytes_over_budget.conditions[0].condition_matched_log[0].filter, "dfo-prod-datasets-maintenance")
    )
    error_message = "The alert must match the budget warning and notify the configured on-call channel."
  }
}
