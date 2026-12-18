mock_provider "google" {
  mock_data "google_project" {
    defaults = { number = "533754688761" }
  }
  mock_data "google_secret_manager_secret_version" {
    defaults = { secret_data = "{\"invokers\":{}}" }
  }
}
mock_provider "time" {}

override_data {
  target = data.google_service_account.apis_deployer
  values = {
    name  = "projects/prod-fin-observatory/serviceAccounts/dfo-apis-deployer@prod-fin-observatory.iam.gserviceaccount.com"
    email = "dfo-apis-deployer@prod-fin-observatory.iam.gserviceaccount.com"
  }
}

run "production_defaults" {
  command = plan

  assert {
    condition = (
      local.datasets_runtime_env.DFO_EMIT_V2_PATHS == "false" &&
      local.datasets_runtime_env.DFO_ADMISSION == "modules" &&
      var.datasets_service_token_audience == null &&
      var.datasets_principal_source == "secret" &&
      !var.v2_mount_graph && !var.v2_mount_components &&
      !var.v2_component_writes && !var.takedown_components
    )
    error_message = "Production starts with legacy links, module admission, bearer authority and Step 6 groups off."
  }
}

run "share_flags_with_background_renderers" {
  command = plan

  variables {
    dfo_emit_v2_paths = true
    dfo_admission     = "classes"
  }

  assert {
    condition = alltrue([
      for envs in [
        local.datasets_runtime_env,
        { for env in google_cloud_run_v2_service.datasets_worker.template[0].containers[0].env : env.name => env.value },
        { for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env : env.name => env.value },
      ] : envs.DFO_EMIT_V2_PATHS == "true" && envs.DFO_ADMISSION == "classes"
    ])
    error_message = "The API, datasets worker and maintenance Job must all receive the selected paths and admission mode."
  }
}

run "refuse_singular_admission_mode" {
  command = plan

  variables {
    dfo_admission = "module"
  }

  expect_failures = [var.dfo_admission]
}
