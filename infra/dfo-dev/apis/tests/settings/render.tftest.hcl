# Plans the root with mocked providers so scripts/apis-settings-parity.test.sh
# can compare the /v2 settings and first-party accounts of every container in
# the plan, and checks that the API service, worker and maintenance Job carry
# them.
mock_provider "google" {
  mock_data "google_project" {
    defaults = { number = "111111111111" }
  }
  mock_data "google_secret_manager_secret_version" {
    defaults = { secret_data = "{\"invokers\":{}}" }
  }
}
mock_provider "time" {}

override_data {
  target = data.google_service_account.apis_deployer
  values = {
    name  = "projects/dev-fin-observatory/serviceAccounts/dfo-apis-deployer@dev-fin-observatory.iam.gserviceaccount.com"
    email = "dfo-apis-deployer@dev-fin-observatory.iam.gserviceaccount.com"
  }
}

# Stand-ins for the values the operator supplies.
variables {
  token_verify_keys_version   = "1"
  datasets_takedown_image     = "example.invalid/dfo-apis@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  datasets_takedown_operators = ["group:operators@example.invalid"]
}

run "render" {
  command = plan

  assert {
    condition     = length(google_secret_manager_secret.records_principal) == 0
    error_message = "Dev must have no Topics records credential."
  }

  assert {
    condition = (
      local.datasets_grant_accounts.publish == tolist(["dfo-dev-ai-run@dev-fin-observatory.iam.gserviceaccount.com"]) &&
      toset(local.datasets_grant_accounts.refresh) == toset(["dfo-dev-ai-run@dev-fin-observatory.iam.gserviceaccount.com", "dfo-dev-website-staging-run@dev-fin-observatory.iam.gserviceaccount.com"]) &&
      local.datasets_grant_accounts.component_accounts == tolist(["dfo-dev-website-staging-run@dev-fin-observatory.iam.gserviceaccount.com"]) &&
      length(local.datasets_grant_accounts.verify) == 0
    )
    error_message = "Account authority must give each dev workload its exact grants."
  }

  # Pull request jobs mint the eval reader, so the records grant must name an
  # account that only the nightly workflow on dev can mint.
  assert {
    condition = (
      tolist(local.datasets_grant_accounts.records) == tolist(["${google_service_account.apis_eval_nightly.account_id}@dev-fin-observatory.iam.gserviceaccount.com"]) &&
      endswith(google_service_account_iam_member.apis_eval_nightly_wif.member, "/attribute.repo_workflow_ref/${var.dfo_apis_repository_id}:DevelopmentFinanceObservatory/apis/.github/workflows/eval-nightly.yml@refs/heads/dev") &&
      !strcontains(local.datasets_principal_env.DATASETS_PRINCIPAL_ACCOUNTS, google_service_account.eval_reader.account_id)
    )
    error_message = "Only the nightly eval on dev may hold the records grant, and the eval reader may hold none."
  }

  assert {
    condition = (
      contains(keys(google_cloud_scheduler_job.datasets_maintenance), "recover") &&
      contains(keys(google_cloud_scheduler_job.datasets_maintenance), "reconcile-slot-holds")
    )
    error_message = "Dev must plan the recover and reconcile-slot-holds triggers."
  }

  # The service's environment merges this local whole (main.tf); the worker and
  # the maintenance Job render it through their own env blocks.
  assert {
    condition = alltrue(flatten([
      for envs in [
        local.v2_container_env,
        { for env in google_cloud_run_v2_service.datasets_worker.template[0].containers[0].env : env.name => env.value },
        { for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env : env.name => env.value },
        ] : [
        for name, value in { DFO_TAKEDOWN_COMPONENTS = "true", DFO_V2_DAILY_LIMIT_SCALE = "1", DATASETS_SERVICE_TOKEN_AUDIENCE = var.datasets_service_token_audience } :
        lookup(envs, name, null) == value
      ]
    ]))
    error_message = "Component takedown, the daily limit scale and the token audience must reach the API service, the datasets worker and the maintenance Job."
  }
}

# env.auto.tfvars holds no value for these until the operator supplies one.
run "refuse_missing_operator_values" {
  command = plan

  variables {
    token_verify_keys_version       = null
    datasets_service_token_audience = "OWNER"
    datasets_takedown_image         = null
    datasets_takedown_operators     = []
  }

  expect_failures = [
    var.token_verify_keys_version,
    var.datasets_service_token_audience,
    var.datasets_takedown_image,
    var.datasets_takedown_operators,
  ]
}

run "refuse_purge_credentials_outside_production" {
  command = plan

  variables {
    datasets_edge_purge_token_version = "1"
    datasets_edge_purge_zone_id       = "0123456789abcdef0123456789abcdef"
  }

  expect_failures = [var.datasets_edge_purge_token_version, var.datasets_edge_purge_zone_id]
}

run "refuse_fractional_daily_limit_scale" {
  command = plan

  variables {
    v2_daily_limit_scale = 1.5
  }

  expect_failures = [var.v2_daily_limit_scale]
}
