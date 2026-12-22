# Values for this environment that the shared stack code in
# infra/stacks/foundation declares with no default.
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
  # The sdk repository has no deployer. Its entry admits its tokens to the pool,
  # and the apis stack binds the end-to-end workflow's identity to its default branch.
  sdk = { name = "sdk", id = "1428553790" }
  # The evals repository has no deployer either. The apis stack binds its results
  # page workflow's identity to its default branch.
  evals = { name = "evals", id = "1469923689" }
  # The site QA repository stays private under its original owner, so its entry names that owner.
  site_qa = { name = "dfo-site-qa", id = "1406139622", owner = { name = "ONEcampaign", id = "6450343" } }
}
website_deployer_account_id    = "dfo-website-staging-deployer"
website_artifact_repository_id = "dfo-website-staging"
state_bucket                   = "tf-state-dfo-dev-dev-fin-observatory"
# This stack reads its applier impersonators and ingestion operators from
# dfo-dev-foundation-principals. Dev's ingestion_operators object is empty,
# since its operators hold their roles by hand or through owner. The ai stack
# reads its token readers from dfo-dev-ai-principals, the apis stack its
# invokers from dfo-dev-apis-principals, and the pipelines stack its runtime
# impersonators from dfo-dev-pipelines-principals.
principals_secret_stacks = ["foundation", "apis", "ai", "pipelines"]
# Dev's plan.yml runs on pull_request, whose ref is refs/pull/<n>/merge, so the
# planner's binding stays repo-scoped. The applier binds to the `dev`
# environment on refs/heads/dev, which apply-stack.yml declares for dfo-dev.
planner_wif_ref         = null
planner_wif_environment = null
applier_wif_ref         = "refs/heads/dev"
applier_wif_environment = "dev"
