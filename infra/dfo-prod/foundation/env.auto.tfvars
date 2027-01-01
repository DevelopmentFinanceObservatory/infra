project_id      = "prod-fin-observatory"
region          = "europe-west1"
namespace       = "dfo-prod"
github_owner    = "DevelopmentFinanceObservatory"
github_owner_id = "305725777"
github_repositories = {
  infra     = { name = "infra", id = "1401633456" }
  ai        = { name = "ai", id = "1401633727", deploy_environment = "production", deploy_branch = "main" }
  apis      = { name = "apis", id = "1401633649", deploy_environment = "production", deploy_branch = "main" }
  dcp       = { name = "dcp", id = "1431071058", deploy_environment = "production", deploy_branch = "main" }
  website   = { name = "website", id = "1401633828", deploy_environment = "production", deploy_branch = "main" }
  docs      = { name = "docs", id = "1401634043" }
  analytics = { name = "analytics", id = "1464310463" }
}
website_deployer_account_id    = "dfo-website-deployer"
website_artifact_repository_id = "dfo-website"
state_bucket                   = "tf-state-dfo-prod-prod-fin-observatory"

# The export of the billing account that pays for dev, prod and the Gemini key
# projects.
billing_export_dataset_id = "billing_export"

# Each stack reads the people it grants or notifies from its
# dfo-prod-<stack>-principals secret.
principals_secret_stacks = ["foundation", "apis", "ai", "telemetry", "pipelines"]

# plan-prod.yml's plan job runs pull-request code in a run dispatched on main,
# which has the applier's ref. The `plan` environment makes that job's token
# match only the planner. A pull_request workflow that a pull request adds has
# the ref refs/pull/<n>/merge and matches neither.
planner_wif_ref         = "refs/heads/main"
planner_wif_environment = "plan"
applier_wif_ref         = "refs/heads/main"
applier_wif_environment = "production"

# dcp's outputs of the same names. The operators, a Google group, come from
# dfo-prod-foundation-principals.
ingestion_workflow_service_account_email = "dfo-prod-dc-ing-wf-sa@prod-fin-observatory.iam.gserviceaccount.com"
ingestion_artifacts_bucket_name          = "dfo-prod-dc-artifacts-prod-fin-observatory"
ingestion_spanner_instance_id            = "dfo-prod-dc-instance"
ingestion_spanner_database_id            = "dfo-prod-dc-db"
