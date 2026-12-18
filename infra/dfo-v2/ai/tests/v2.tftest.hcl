mock_provider "google" {
  mock_data "google_service_account" {
    defaults = {
      email = "dfo-ai-deployer@v2-fin-observatory.iam.gserviceaccount.com"
      name  = "projects/v2-fin-observatory/serviceAccounts/dfo-ai-deployer@v2-fin-observatory.iam.gserviceaccount.com"
    }
  }
  mock_data "google_compute_network" {
    defaults = {
      id = "projects/v2-fin-observatory/global/networks/dfo-v2-apis-psc"
    }
  }
  mock_data "google_compute_subnetwork" {
    defaults = {
      id = "projects/v2-fin-observatory/regions/northamerica-northeast1/subnetworks/dfo-v2-apis-psc-subnet"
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

run "service_without_langfuse" {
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
      google_artifact_registry_repository.ai.repository_id == "dfo-ai" &&
      google_artifact_registry_repository_iam_member.ai_deployer_writer.repository == google_artifact_registry_repository.ai.repository_id &&
      google_artifact_registry_repository_iam_member.ai_deployer_writer.member == "serviceAccount:dfo-ai-deployer@v2-fin-observatory.iam.gserviceaccount.com"
    )
    error_message = "The ai deployer writes to this root's own dfo-ai repository alone."
  }

  assert {
    condition = (
      data.google_compute_subnetwork.apis_psc.name == "dfo-v2-apis-psc-subnet" &&
      data.google_compute_subnetwork.apis_psc.region == "northamerica-northeast1"
    )
    error_message = "The service reads the API root's subnet by name and region."
  }
}

run "export_needs_tracing" {
  command = plan

  variables {
    langfuse_export_enabled = true
  }

  expect_failures = [var.langfuse_tracing_enabled]
}
