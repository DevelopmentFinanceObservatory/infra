mock_provider "google" {
  mock_resource "google_iam_workload_identity_pool" {
    defaults = { workload_identity_pool_id = "github-v2-deploy" }
  }
}

run "each_repository_deploys_only_from_v2" {
  command = plan

  # Each whole condition, written out, so a dropped or widened clause fails.
  assert {
    condition     = google_iam_workload_identity_pool_provider.apis.attribute_condition == "assertion.repository_id == '1401633649' && assertion.ref == 'refs/heads/v2' && assertion.environment == 'v2' && assertion.event_name in ['push', 'workflow_dispatch'] && assertion.workflow_ref == 'DevelopmentFinanceObservatory/apis/.github/workflows/deploy-v2.yml@refs/heads/v2' && assertion.job_workflow_ref == 'DevelopmentFinanceObservatory/apis/.github/workflows/deploy.yml@refs/heads/v2'"
    error_message = "The apis provider admits only the apis repository's deploy-v2.yml on v2, in its v2 environment, on push or dispatch."
  }

  assert {
    condition     = google_iam_workload_identity_pool_provider.consumer["ai"].attribute_condition == "assertion.repository_id == '1401633727' && assertion.ref == 'refs/heads/v2' && assertion.environment == 'v2' && assertion.event_name in ['push', 'workflow_dispatch'] && assertion.workflow_ref == 'DevelopmentFinanceObservatory/ai/.github/workflows/deploy-v2.yml@refs/heads/v2' && assertion.job_workflow_ref == 'DevelopmentFinanceObservatory/ai/.github/workflows/build-deploy.yml@refs/heads/v2'"
    error_message = "The ai provider admits only the ai repository's deploy-v2.yml on v2, in its v2 environment, on push or dispatch."
  }

  assert {
    condition     = google_iam_workload_identity_pool_provider.consumer["website"].attribute_condition == "assertion.repository_id == '1401633828' && assertion.ref == 'refs/heads/v2' && assertion.environment == 'v2' && assertion.event_name in ['push', 'workflow_dispatch'] && assertion.workflow_ref == 'DevelopmentFinanceObservatory/website/.github/workflows/deploy-v2.yml@refs/heads/v2' && assertion.job_workflow_ref == 'DevelopmentFinanceObservatory/website/.github/workflows/build-migrate-deploy.yml@refs/heads/v2'"
    error_message = "The website provider admits only the website repository's deploy-v2.yml on v2, in its v2 environment, on push or dispatch."
  }

  assert {
    condition     = alltrue([for provider in google_iam_workload_identity_pool_provider.consumer : provider.workload_identity_pool_id == "github-v2-deploy"])
    error_message = "Each consumer provider sits in the deploy pool."
  }

  assert {
    condition = (
      google_service_account_iam_member.consumer_deploy["ai"].service_account_id == "projects/v2-fin-observatory/serviceAccounts/dfo-ai-deployer@v2-fin-observatory.iam.gserviceaccount.com" &&
      endswith(google_service_account_iam_member.consumer_deploy["ai"].member, "/attribute.repository_id/1401633727") &&
      endswith(google_service_account_iam_member.consumer_deploy["website"].member, "/attribute.repository_id/1401633828") &&
      google_service_account.website_deployer.account_id == "dfo-website-deployer" &&
      google_service_account_iam_member.deploy.role == "roles/iam.workloadIdentityUser" &&
      alltrue([for binding in google_service_account_iam_member.consumer_deploy : binding.role == "roles/iam.workloadIdentityUser"])
    )
    error_message = "Each repository's tokens impersonate only its own deployer."
  }
}
