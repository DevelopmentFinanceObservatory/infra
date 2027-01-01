project_id      = "dev-fin-observatory"
region          = "northamerica-northeast1"
namespace       = "dfo-dev"
github_owner    = "DevelopmentFinanceObservatory"
github_owner_id = "305725777"
github_repositories = {
  infra   = { name = "infra", id = "1401633456" }
  ai      = { name = "ai", id = "1401633727", deploy_environment = "dev", deploy_branch = "dev" }
  apis    = { name = "apis", id = "1401633649", deploy_environment = "dev", deploy_branch = "dev" }
  dcp     = { name = "dcp", id = "1431071058", deploy_environment = "dev", deploy_branch = "dev" }
  website = { name = "website", id = "1401633828", deploy_environment = "dev", deploy_branch = "dev" }
  docs    = { name = "docs", id = "1401634043" }
  # No deployer. The entry admits the repository's tokens to the pool, and the
  # apis stack binds the end-to-end workflow's identity to its default branch.
  sdk = { name = "sdk", id = "1428553790" }
  # No deployer either. The apis stack binds its results page workflow's
  # identity to its default branch.
  evals = { name = "evals", id = "1469923689" }
  # Private under its original owner, so its entry names that owner.
  site_qa = { name = "dfo-site-qa", id = "1406139622", owner = { name = "ONEcampaign", id = "6450343" } }
}
website_deployer_account_id    = "dfo-website-staging-deployer"
website_artifact_repository_id = "dfo-website-staging"
state_bucket                   = "tf-state-dfo-dev-dev-fin-observatory"
# Each stack reads the people it grants or notifies from its
# dfo-dev-<stack>-principals secret. Dev's `ingestion_operators` is empty, since
# its operators hold their roles by hand or through owner.
principals_secret_stacks = ["foundation", "apis", "ai", "pipelines"]
# Dev's plan.yml runs on pull_request, whose ref is refs/pull/<n>/merge, so the
# planner's binding stays repo-scoped. apply-stack.yml declares the `dev`
# environment for dfo-dev.
planner_wif_ref         = null
planner_wif_environment = null
applier_wif_ref         = "refs/heads/dev"
applier_wif_environment = "dev"
