mock_provider "google" {
  mock_data "google_service_account" {
    defaults = {
      email = "dfo-ai-deployer@v2-fin-observatory.iam.gserviceaccount.com"
      name  = "projects/v2-fin-observatory/serviceAccounts/dfo-ai-deployer@v2-fin-observatory.iam.gserviceaccount.com"
    }
  }
}

mock_provider "google" {
  alias = "sql"
}

override_data {
  target = module.principals.data.google_secret_manager_secret_version.this
  values = { secret_data = "{\"mcp_token_readers\":{},\"studio_token_readers\":{}}" }
}

override_data {
  target = module.testers.data.google_secret_manager_secret_version.this
  values = { secret_data = "{\"invokers\":{\"testers\":\"group:v2-testers@example.org\"}}" }
}

run "private_service_without_langfuse" {
  command = plan

  assert {
    condition = (
      module.ai_service.service_name == "dfo-v2-ai" &&
      google_sql_database.ai_sessions.name == "ai-sessions" &&
      google_sql_database.ai_sessions.instance == "dfo-v2-platform-postgres" &&
      length(data.google_secret_manager_secret.langfuse_public_key) == 0 &&
      length(data.google_secret_manager_secret.langfuse_secret_key) == 0 &&
      length(google_cloud_run_v2_job.langfuse_export) == 0
    )
    error_message = "v2 runs one ai service on the v2 instance's ai-sessions database, with no Langfuse key or export Job."
  }

  assert {
    condition = (
      google_cloud_run_v2_service_iam_member.ai_tester_invoker["testers"].role == "roles/run.invoker" &&
      google_cloud_run_v2_service_iam_member.ai_tester_viewer["testers"].role == "roles/run.viewer" &&
      google_cloud_run_v2_service_iam_member.ai_tester_invoker["testers"].member == "group:v2-testers@example.org" &&
      google_artifact_registry_repository_iam_member.ai_deployer_writer.repository == "datacommons" &&
      google_artifact_registry_repository_iam_member.ai_deployer_writer.member == "serviceAccount:dfo-ai-deployer@v2-fin-observatory.iam.gserviceaccount.com"
    )
    error_message = "The API's invokers reach the service through the proxy, and only the ai deployer writes its images."
  }
}

run "export_needs_tracing" {
  command = plan

  variables {
    langfuse_export_enabled = true
  }

  expect_failures = [var.langfuse_tracing_enabled]
}
