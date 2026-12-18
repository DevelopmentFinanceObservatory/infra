mock_provider "google" {
  mock_resource "google_iam_workload_identity_pool" {
    defaults = { workload_identity_pool_id = "github-v2-deploy" }
  }
}

run "each_repository_deploys_only_from_v2" {
  command = plan

  assert {
    condition = alltrue([
      for name, repository_id in { apis = "1401633649", ai = "1401633727", website = "1401633828" } :
      strcontains(
        name == "apis" ? google_iam_workload_identity_pool_provider.apis.attribute_condition : google_iam_workload_identity_pool_provider.consumer[name].attribute_condition,
        "assertion.repository_id == '${repository_id}' && assertion.ref == 'refs/heads/v2' && assertion.environment == 'v2'"
      )
    ])
    error_message = "Each provider admits one repository's v2 branch in its v2 environment."
  }

  assert {
    condition = (
      strcontains(google_iam_workload_identity_pool_provider.consumer["ai"].attribute_condition, "assertion.job_workflow_ref == 'DevelopmentFinanceObservatory/ai/.github/workflows/build-deploy.yml@refs/heads/v2'") &&
      strcontains(google_iam_workload_identity_pool_provider.consumer["website"].attribute_condition, "assertion.job_workflow_ref == 'DevelopmentFinanceObservatory/website/.github/workflows/build-migrate-deploy.yml@refs/heads/v2'") &&
      alltrue([for provider in google_iam_workload_identity_pool_provider.consumer : provider.workload_identity_pool_id == "github-v2-deploy"])
    )
    error_message = "Each provider names its repository's reusable deploy workflow at the v2 tip, in the deploy pool."
  }

  assert {
    condition = (
      google_service_account_iam_member.consumer_deploy["ai"].service_account_id == "projects/v2-fin-observatory/serviceAccounts/dfo-ai-deployer@v2-fin-observatory.iam.gserviceaccount.com" &&
      endswith(google_service_account_iam_member.consumer_deploy["ai"].member, "/attribute.repository_id/1401633727") &&
      endswith(google_service_account_iam_member.consumer_deploy["website"].member, "/attribute.repository_id/1401633828") &&
      google_service_account.website_deployer.account_id == "dfo-website-deployer"
    )
    error_message = "Each repository's tokens impersonate only its own deployer."
  }
}
