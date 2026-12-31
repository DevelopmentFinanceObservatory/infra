# Plans the root with mocked providers so scripts/apis-settings-parity.test.sh
# can compare the v2 settings of every container in the plan, and checks that
# the API service, worker and maintenance Job carry each setting.
mock_provider "google" {
  mock_data "google_project" {
    defaults = { number = "111111111111" }
  }
  mock_data "google_secret_manager_secret_version" {
    defaults = { secret_data = "{\"invokers\":{}}" }
  }
}
mock_provider "time" {}

# Read from env.auto.tfvars.
variable "v2_settings" {
  type = map(string)
}

override_data {
  target = data.google_service_account.apis_deployer
  values = {
    name  = "projects/dev-fin-observatory/serviceAccounts/dfo-apis-deployer@dev-fin-observatory.iam.gserviceaccount.com"
    email = "dfo-apis-deployer@dev-fin-observatory.iam.gserviceaccount.com"
  }
}

run "render" {
  command = plan

  assert {
    condition = (
      length(google_secret_manager_secret.records_principal) == 0 &&
      length(local.records_principal_secret_env) == 0
    )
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

  # The service's environment merges this local whole (main.tf); the worker and
  # the maintenance Job render it through their own env blocks.
  assert {
    condition = alltrue(flatten([
      for envs in [
        local.v2_container_env,
        { for env in google_cloud_run_v2_service.datasets_worker.template[0].containers[0].env : env.name => env.value },
        { for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env : env.name => env.value },
      ] : [for name, value in var.v2_settings : lookup(envs, name, null) == value]
    ]))
    error_message = "Every v2 setting must reach the API service, the datasets worker and the maintenance Job with its value."
  }
}

# The edit README.md, "Order of the account switch", makes once every caller
# sends its account's token.
run "account_switch" {
  command = plan

  variables {
    datasets_recover_schedule_enabled              = true
    datasets_reconcile_slot_holds_schedule_enabled = true
    v2_settings                                    = merge(var.v2_settings, { DATASETS_PRINCIPAL_SOURCE = "account" })
  }

  assert {
    condition = (
      contains(keys(google_cloud_scheduler_job.datasets_maintenance), "recover") &&
      contains(keys(google_cloud_scheduler_job.datasets_maintenance), "reconcile-slot-holds")
    )
    error_message = "The switch must plan the recover and reconcile-slot-holds triggers."
  }
}
