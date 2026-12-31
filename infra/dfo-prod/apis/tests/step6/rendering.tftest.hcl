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

# Stand-ins for the values the operator supplies.
variables {
  token_verify_keys_version         = "1"
  datasets_takedown_image           = "example.invalid/dfo-apis@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  datasets_takedown_operators       = ["group:operators@example.invalid"]
  datasets_edge_purge_token_version = "8"
  datasets_edge_purge_zone_id       = "00000000000000000000000000000000"
}

run "refuse_cpu_cloud_run_does_not_take" {
  command = plan

  variables {
    apis_cpu = "1000m"
  }

  expect_failures = [var.apis_cpu]
}

run "refuse_memory_above_the_vcpu_bound" {
  command = plan

  variables {
    apis_cpu    = "2"
    apis_memory = "9Gi"
  }

  expect_failures = [var.apis_memory]
}
