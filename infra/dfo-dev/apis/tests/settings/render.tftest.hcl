# Plans the root with mocked providers so scripts/apis-settings-parity.test.sh
# can compare the v2 settings of every container in the plan, and checks that
# the API service, worker and maintenance Job carry each setting. The mocked
# secret names a takedown operator, which a plan with takedowns on needs.
mock_provider "google" {
  mock_data "google_project" {
    defaults = { number = "111111111111" }
  }
  mock_data "google_secret_manager_secret_version" {
    defaults = { secret_data = "{\"invokers\":{},\"takedown_operators\":{\"operators\":\"group:operators@example.invalid\"}}" }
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

run "render" {
  command = plan

  assert {
    condition = (
      length(google_secret_manager_secret.records_principal) == 0 &&
      length(local.records_principal_secret_env) == 0
    )
    error_message = "Dev must have no Topics records credential."
  }

  # Any pull request job can mint the eval reader, so only the account of the
  # nightly workflow on dev may hold a grant.
  assert {
    condition = (
      local.datasets_grant_accounts.records == [local.datasets_eval_account] &&
      toset(local.datasets_grant_accounts.publish) == toset([local.datasets_ai_account, local.datasets_eval_account]) &&
      toset(local.datasets_grant_accounts.refresh) == toset([local.datasets_ai_account, local.datasets_website_account]) &&
      local.datasets_grant_accounts.pin == tolist([local.datasets_website_account]) &&
      local.datasets_grant_accounts.component_accounts == tolist([local.datasets_website_account]) &&
      length(local.datasets_grant_accounts.verify) == 0 &&
      local.datasets_eval_account == "${google_service_account.apis_eval_nightly.account_id}@dev-fin-observatory.iam.gserviceaccount.com" &&
      endswith(google_service_account_iam_member.apis_eval_nightly_wif.member, "/attribute.repo_workflow_ref/${var.dfo_apis_repository_id}:DevelopmentFinanceObservatory/apis/.github/workflows/eval-nightly.yml@refs/heads/dev")
    )
    error_message = "Each account must hold its exact grants on dev, with records and publish for the nightly eval alone beside the assistant."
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

  # recover names the spend row of a deleted account by a digest under this key.
  assert {
    condition = one([
      for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env :
      env.value_source[0].secret_key_ref[0].secret if env.name == "DFO_CALLER_HMAC_KEY"
    ]) == google_secret_manager_secret.caller_hmac_key.secret_id
    error_message = "The maintenance Job must read the caller key that the API service reads."
  }
}
