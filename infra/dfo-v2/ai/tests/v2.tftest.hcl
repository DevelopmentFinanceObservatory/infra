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
      data.google_secret_manager_secret.typesafe[0].project == "dev-fin-observatory" &&
      data.google_secret_manager_secret.typesafe[0].secret_id == "dfo-dev-ai-typesafe-api-key" &&
      length(google_cloud_run_v2_job.langfuse_export) == 0
    )
    error_message = "v2 runs one ai service on the v2 instance's ai-sessions database, with dev's Jev key and no Langfuse key or export Job."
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
      module.psc_network.subnetwork_name == "dfo-v2-apis-psc-subnet" &&
      module.psc_network.subnetwork_region == "northamerica-northeast1"
    )
    error_message = "The service reads the API root's subnet by name and region."
  }

  # A chart view's iframe loads these files from the MCP host's browser with
  # no bearer, so they come from this public service, never the private site.
  assert {
    condition     = var.presentation_public_url == "https://${module.ai_service.service_name}-950587840944.${var.region}.run.app/mcp/presentation"
    error_message = "presentation_public_url is this service's own /mcp/presentation."
  }
}

# harness_maintenance_jobs.tf on v2: four Jobs created, none imported, each on
# the API root's subnet and in a mode that writes nothing.
run "maintenance_jobs" {
  command = plan

  assert {
    condition = (
      var.adopt_hand_made_plan_rewrite_job == false &&
      { for tool, job in google_cloud_run_v2_job.harness_maintenance : tool => job.name } == {
        "plan-rewrite"        = "dfo-v2-ai-plan-rewrite"
        "price-key-rewrite"   = "dfo-v2-ai-price-key-rewrite"
        "conversion-restore"  = "dfo-v2-ai-conversion-restore"
        "cited-frames-export" = "dfo-v2-ai-cited-frames-export"
      }
    )
    error_message = "v2 creates the four dfo-v2-ai-<tool> Jobs and adopts no hand-made Job."
  }

  assert {
    condition = { for tool, grant in google_cloud_run_v2_job_iam_member.harness_maintenance_deployer_run_developer : tool => [grant.name, grant.role, grant.member] } == {
      for tool, job in google_cloud_run_v2_job.harness_maintenance : tool => [job.name, "roles/run.developer", "serviceAccount:dfo-ai-deployer@v2-fin-observatory.iam.gserviceaccount.com"]
    }
    error_message = "The ai deployer holds roles/run.developer on each of the four Jobs."
  }

  assert {
    condition = alltrue([for job in google_cloud_run_v2_job.harness_maintenance : (
      job.template[0].template[0].containers[0].image == module.ai_service.image &&
      job.template[0].template[0].max_retries == 0 &&
      job.template[0].template[0].vpc_access[0].network_interfaces[0].subnetwork == "projects/v2-fin-observatory/regions/northamerica-northeast1/subnetworks/dfo-v2-apis-psc-subnet" &&
      job.template[0].template[0].vpc_access[0].network_interfaces[0].network == "projects/v2-fin-observatory/global/networks/dfo-v2-apis-psc"
    )])
    error_message = "Each Job starts on the service's image, never retries, and egresses onto the API root's subnet."
  }

  assert {
    condition = { for tool, job in google_cloud_run_v2_job.harness_maintenance : tool => job.template[0].template[0].containers[0].args } == {
      "plan-rewrite"        = tolist(["-m", "harness.db.plan_rewrite", "--count"])
      "price-key-rewrite"   = tolist(["-m", "harness.db.price_key_rewrite", "--help"])
      "conversion-restore"  = tolist(["-m", "harness.db.conversion_restore"])
      "cited-frames-export" = tolist(["-m", "harness.cited_frames_export", "--help"])
    }
    error_message = "Each Job defaults to its tool's mode that writes nothing."
  }
}

run "export_needs_tracing" {
  command = plan

  variables {
    langfuse_export_enabled = true
  }

  expect_failures = [var.langfuse_tracing_enabled]
}

run "calls_the_api_at_its_own_address" {
  command = plan

  variables {
    dfo_apis_url           = "https://api-trial-services.developmentfinance.org"
    apis_public_address    = true
    apis_id_token_audience = "https://dfo-v2-apis-950587840944.northamerica-northeast1.run.app"
    apis_access_secret_ids = { client_id = "access-id", client_secret = "access-secret" }
  }

  assert {
    condition = (
      tomap(local.public_apis_env) == tomap({
        APIS_PUBLIC_ADDRESS    = "true"
        APIS_ID_TOKEN_AUDIENCE = "https://dfo-v2-apis-950587840944.northamerica-northeast1.run.app"
      }) &&
      local.public_apis_secret_env.APIS_ACCESS_CLIENT_ID.secret_id == "access-id" &&
      local.public_apis_secret_env.APIS_ACCESS_CLIENT_SECRET.secret_id == "access-secret"
    )
    error_message = "The AI service proves itself to the API and passes Access."
  }

  assert {
    condition = { for tool, job in google_cloud_run_v2_job.harness_maintenance : tool => length([
      for env in job.template[0].template[0].containers[0].env : env if startswith(env.name, "APIS_")
      ]) } == {
      "plan-rewrite"        = 0
      "price-key-rewrite"   = 4
      "conversion-restore"  = 0
      "cited-frames-export" = 0
    }
    error_message = "The one Job that calls the API reaches it as the service does."
  }
}

run "refuses_a_public_address_with_no_audience" {
  command = plan

  variables {
    dfo_apis_url        = "https://api-trial-services.developmentfinance.org"
    apis_public_address = true
  }

  expect_failures = [var.apis_id_token_audience]
}
