terraform {
  required_version = ">= 1.11"

  backend "gcs" {
    bucket = "tf-state-v2-fin-observatory"
    prefix = "terraform/state/dfo-v2/deploy-identity"
  }

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.41.0"
    }
  }
}

locals {
  project        = "v2-fin-observatory"
  project_number = "950587840944"
  repository_id  = "1401633649"
  workflows      = "DevelopmentFinanceObservatory/apis/.github/workflows"
  ref            = "refs/heads/v2"
}

provider "google" {
  project = local.project
  region  = "northamerica-northeast1"
}

resource "google_service_account" "deployer" {
  account_id   = "dfo-apis-deployer"
  display_name = "DFO v2 API deployer"
}

# Separate from fixture federation. A pool member must never match both jobs.
resource "google_iam_workload_identity_pool" "deploy" {
  workload_identity_pool_id = "github-v2-deploy"
  display_name              = "DFO v2 API deployment"
}

resource "google_iam_workload_identity_pool_provider" "apis" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.deploy.workload_identity_pool_id
  workload_identity_pool_provider_id = "apis"
  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
  attribute_mapping = {
    "google.subject"          = "assertion.sub"
    "attribute.repository_id" = "assertion.repository_id"
  }
  attribute_condition = join(" && ", [
    "assertion.repository_id == '${local.repository_id}'",
    "assertion.ref == '${local.ref}'",
    "assertion.environment == 'v2'",
    # A push deploys the v2 tip. A dispatch from the v2 tip rolls back to an
    # ancestor named in its target_sha input, with the tip's workflow.
    "assertion.event_name in ['push', 'workflow_dispatch']",
    "assertion.workflow_ref == '${local.workflows}/deploy-v2.yml@${local.ref}'",
    "assertion.job_workflow_ref == '${local.workflows}/deploy.yml@${local.ref}'",
  ])
}

resource "google_service_account_iam_member" "deploy" {
  service_account_id = google_service_account.deployer.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/projects/${local.project_number}/locations/global/workloadIdentityPools/${google_iam_workload_identity_pool.deploy.workload_identity_pool_id}/attribute.repository_id/${local.repository_id}"
  depends_on         = [google_iam_workload_identity_pool_provider.apis]
}

# The same trust for the ai and website repositories' `v2` branches, one
# provider and one deployer each. A token that passes one repository's
# provider carries that repository's id, so it matches only that repository's
# deployer. The ai deployer is ../foundation's dfo-ai-deployer, which ../apis
# already names for the reference gate Job. Each deployer's resource access
# sits beside the service it deploys: ../ai and ../website grant the registry
# writer, and the shared stacks grant run.developer and actAs.
locals {
  consumers = {
    ai = {
      repository_id   = "1401633727"
      workflows       = "DevelopmentFinanceObservatory/ai/.github/workflows"
      reusable        = "build-deploy.yml"
      service_account = "projects/${local.project}/serviceAccounts/dfo-ai-deployer@${local.project}.iam.gserviceaccount.com"
    }
    website = {
      repository_id   = "1401633828"
      workflows       = "DevelopmentFinanceObservatory/website/.github/workflows"
      reusable        = "build-migrate-deploy.yml"
      service_account = google_service_account.website_deployer.name
    }
  }
}

resource "google_service_account" "website_deployer" {
  account_id   = "dfo-website-deployer"
  display_name = "DFO v2 website deployer"
}

resource "google_iam_workload_identity_pool_provider" "consumer" {
  for_each = local.consumers

  workload_identity_pool_id          = google_iam_workload_identity_pool.deploy.workload_identity_pool_id
  workload_identity_pool_provider_id = "${each.key}-deploy" # at least 4 characters
  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
  attribute_mapping = {
    "google.subject"          = "assertion.sub"
    "attribute.repository_id" = "assertion.repository_id"
  }
  attribute_condition = join(" && ", [
    "assertion.repository_id == '${each.value.repository_id}'",
    "assertion.ref == '${local.ref}'",
    "assertion.environment == 'v2'",
    "assertion.event_name in ['push', 'workflow_dispatch']",
    "assertion.workflow_ref == '${each.value.workflows}/deploy-v2.yml@${local.ref}'",
    "assertion.job_workflow_ref == '${each.value.workflows}/${each.value.reusable}@${local.ref}'",
  ])
}

resource "google_service_account_iam_member" "consumer_deploy" {
  for_each = local.consumers

  service_account_id = each.value.service_account
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/projects/${local.project_number}/locations/global/workloadIdentityPools/${google_iam_workload_identity_pool.deploy.workload_identity_pool_id}/attribute.repository_id/${each.value.repository_id}"
  depends_on         = [google_iam_workload_identity_pool_provider.consumer]
}

output "consumer_workload_identity_providers" {
  description = "WIF_PROVIDER for the ai and website repositories' v2 GitHub Environments."
  value       = { for name, provider in google_iam_workload_identity_pool_provider.consumer : name => provider.name }
}

output "consumer_service_accounts" {
  description = "WIF_SA for the ai and website repositories' v2 GitHub Environments."
  value = {
    ai      = "dfo-ai-deployer@${local.project}.iam.gserviceaccount.com"
    website = google_service_account.website_deployer.email
  }
}

output "workload_identity_provider" {
  value = google_iam_workload_identity_pool_provider.apis.name
}

output "service_account" {
  value = google_service_account.deployer.email
}
