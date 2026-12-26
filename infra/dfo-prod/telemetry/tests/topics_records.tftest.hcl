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

run "only_topics_specs_mounts_the_records_secret" {
  command = plan

  variables {
    analytics_jobs_enabled = true
    analytics_jobs_image   = "europe-west1-docker.pkg.dev/prod-fin-observatory/analytics/dfo-analytics:test"
  }

  assert {
    condition = (
      one([
        for env in google_cloud_run_v2_job.analytics["topics-specs"].template[0].template[0].containers[0].env :
        env.value_source[0].secret_key_ref[0].secret if env.name == "TOPICS_RECORDS_PRINCIPAL"
      ]) == "dfo-prod-records-principal" &&
      [for key, grant in local.analytics_job_secret_grants : key if grant.secret == "dfo-prod-records-principal"] == ["topics-specs TOPICS_RECORDS_PRINCIPAL"] &&
      [for key, grant in local.analytics_job_secret_grants : key if grant.secret == "dfo-prod-verify-principal"] == ["replay VERIFY_PRINCIPAL"] &&
      try(google_secret_manager_secret_iam_member.analytics_job_secret_accessor["topics-specs TOPICS_RECORDS_PRINCIPAL"].role, null) == "roles/secretmanager.secretAccessor" &&
      google_service_account.analytics_job["topic-specs"].account_id == "dfo-prod-analytics-topic-specs"
    )
    error_message = "Topics specs alone must mount the records credential and replay alone must mount the verify credential."
  }
}
