terraform {
  required_version = ">= 1.7"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 5.11.0"
    }
    google-beta = {
      source  = "hashicorp/google-beta"
      version = ">= 5.11.0"
    }
  }
}

# google_billing_budget needs these two: the Cloud Billing Budget API rejects a
# call with no quota project.
provider "google" {
  project               = var.project_id
  region                = var.region
  user_project_override = true
  billing_project       = var.project_id
}

# Only google_project_service_identity below needs the beta provider.
provider "google-beta" {
  project               = var.project_id
  region                = var.region
  user_project_override = true
  billing_project       = var.project_id
}

data "google_project" "this" {}

resource "google_project_service" "apis" {
  for_each = toset([
    "iam.googleapis.com",
    "iamcredentials.googleapis.com",
    "sts.googleapis.com",
    "cloudresourcemanager.googleapis.com",
    "artifactregistry.googleapis.com",
    "workflows.googleapis.com",
  ])
  service            = each.key
  disable_on_destroy = false
}

# Google creates a service's agent some time after the API is first enabled. The
# dcp stack grants the Workflows agent a role and creates a workflow in one
# apply, which fails on a new project with "Workflows service agent does not
# exist". Foundation applies before dcp, so the agent exists by then.
resource "google_project_service_identity" "workflows" {
  provider = google-beta
  service  = "workflows.googleapis.com"

  depends_on = [google_project_service.apis]
}

# Shared by the dfo-dcp, dfo-ai and dfo-apis images. Tags are mutable, so a
# consumer that needs the exact image pins a digest. Immutable tags would also
# block deletion, and a rebuild with a different digest for a SHA already pushed
# would then need a new commit.
resource "google_artifact_registry_repository" "datacommons" {
  location      = var.region
  repository_id = "datacommons"
  format        = "DOCKER"
  description   = "DFO Data Commons service images"

  # A keep rule wins over a delete rule whatever their order. A Cloud Run
  # rollback depends on `keep_count`: it fails once this policy has deleted the
  # revision's image.
  cleanup_policy_dry_run = false

  cleanup_policies {
    id     = "keep-recent"
    action = "KEEP"
    most_recent_versions {
      keep_count = 10
    }
  }

  # docs/switch-to-v2.md tags the images a way back needs with this prefix.
  cleanup_policies {
    id     = "keep-way-back"
    action = "KEEP"
    condition {
      tag_state    = "TAGGED"
      tag_prefixes = ["way-back-"]
    }
  }

  cleanup_policies {
    id     = "delete-stale"
    action = "DELETE"
    condition {
      older_than = "2592000s"
      tag_state  = "TAGGED"
    }
  }

  depends_on = [google_project_service.apis]
}

# Separate from `datacommons` so that only dfo-dcp-deployer can write it.
# Artifact Registry IAM stops at the repository and the buildcache tag moves on
# every push, so in a shared one ai or apis could overwrite dcp's cache
# manifests.
resource "google_artifact_registry_repository" "dcp_build_cache" {
  location      = var.region
  repository_id = "dfo-dcp-build-cache"
  format        = "DOCKER"
  description   = "BuildKit cache manifests for dcp, writable by dfo-dcp-deployer only"

  cleanup_policy_dry_run = false

  # The buildcache tag moves to the newest manifest, so the ones to reclaim are
  # untagged. `TAGGED` would miss them.
  cleanup_policies {
    id     = "delete-stale"
    action = "DELETE"
    condition {
      older_than = "1209600s"
      tag_state  = "ANY"
    }
  }

  cleanup_policies {
    id     = "keep-recent"
    action = "KEEP"
    most_recent_versions {
      keep_count = 2
    }
  }

  depends_on = [google_project_service.apis]
}

# Separate from `datacommons` so that only the website deployer can write it.
# Artifact Registry IAM stops at the repository, and dev's `dev` branch deploys
# on every push with no review, so in a shared one that push would reach the
# dcp, ai and apis images.
resource "google_artifact_registry_repository" "website" {
  location      = var.region
  repository_id = var.website_artifact_repository_id
  format        = "DOCKER"
  description   = "dfo-website ${var.github_repositories["website"].deploy_environment} service images, writable by ${var.website_deployer_account_id} only"

  cleanup_policy_dry_run = false

  cleanup_policies {
    id     = "keep-recent"
    action = "KEEP"
    most_recent_versions {
      keep_count = 10
    }
  }

  # docs/switch-to-v2.md tags the images a way back needs with this prefix.
  cleanup_policies {
    id     = "keep-way-back"
    action = "KEEP"
    condition {
      tag_state    = "TAGGED"
      tag_prefixes = ["way-back-"]
    }
  }

  cleanup_policies {
    id     = "delete-stale"
    action = "DELETE"
    condition {
      older_than = "2592000s"
      tag_state  = "TAGGED"
    }
  }

  depends_on = [google_project_service.apis]
}

resource "google_iam_workload_identity_pool" "github" {
  workload_identity_pool_id = var.pool_id
  display_name              = "GitHub Actions"
  description               = "WIF pool for GitHub Actions across DFO repos"
  disabled                  = false

  depends_on = [google_project_service.apis]
}

resource "google_iam_workload_identity_pool_provider" "github" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = var.provider_id
  display_name                       = "GitHub OIDC"

  # The composed attributes let a deployer binding name a GitHub Environment, a
  # git ref, both, or a workflow file and its ref, without the raw `sub` claim.
  # GitHub changes the shape of `sub` per repository without notice
  # (`repo:<owner>/<repo>` or `repo:<owner>@<owner_id>/<repo>@<repo_id>`), and a
  # binding on it then fails with a 403 at the deploy's auth step.
  #
  # `repo_env_ref` pins environment and ref at once, which an image deployer
  # needs. The environment's deployment branch policy is in the service
  # repository, and widening it would let more branches mint the identity while
  # Terraform plans clean. Requiring the ref as well keeps the boundary in GCP
  # IAM.
  #
  # They compose from `repository_id` because a rename or transfer keeps the id.
  # A binding on the name would stop matching, and Terraform would still plan
  # clean.
  #
  # The mapping is evaluated for every token the pool exchanges, including jobs
  # with no `environment` claim, such as the apis repository's search eval jobs,
  # and an unguarded concatenation would fail those exchanges. The guards use
  # `in` and nested ternaries because Google documents both for mappings, unlike
  # `has()` and `&&`. The fallback is the bare repository id: digits only, so it
  # cannot equal a binding of the form `<repository_id>:<value>`.
  attribute_mapping = {
    "google.subject"                = "assertion.sub"
    "attribute.repository"          = "assertion.repository"
    "attribute.repository_owner"    = "assertion.repository_owner"
    "attribute.repository_id"       = "assertion.repository_id"
    "attribute.repository_owner_id" = "assertion.repository_owner_id"
    "attribute.repo_environment"    = "'environment' in assertion ? assertion.repository_id + ':' + assertion.environment : assertion.repository_id"
    "attribute.repo_ref"            = "'ref' in assertion ? assertion.repository_id + ':' + assertion.ref : assertion.repository_id"
    "attribute.repo_env_ref"        = "'environment' in assertion ? ('ref' in assertion ? assertion.repository_id + ':' + assertion.environment + ':' + assertion.ref : assertion.repository_id) : assertion.repository_id"
    "attribute.repo_workflow_ref"   = "'workflow_ref' in assertion ? assertion.repository_id + ':' + assertion.workflow_ref : assertion.repository_id"
  }
  # Required: a provider for the GitHub issuer is rejected without a condition.
  # It names the immutable owner and repository ids, because a released GitHub
  # name can be registered by someone else. It limits the token exchange itself,
  # before any deployer's binding, to the repositories that use this pool. Each
  # clause pairs one owner's id with that owner's repository ids, so a
  # repository is admitted only under the owner that lists it.
  #
  # Every deployer identity below shares this condition. A mistake here cuts off
  # every GitHub Actions run, including the applier that would fix it, and
  # recovery then needs a person to run Terraform locally with owner
  # credentials.
  attribute_condition = length(local.wif_owner_clauses) == 1 ? local.wif_owner_clauses[0] : join(" || ", [for clause in local.wif_owner_clauses : "(${clause})"])

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

# Each deployer's `repository` comes from the map that gates the provider's
# condition, so a role missing from the map fails at plan time, before a binding
# exists whose token the condition would reject. A new deployer needs an entry
# in `var.github_repositories` and a reference to it here.
locals {
  repository_owner    = { for role, repo in var.github_repositories : role => repo.owner != null ? repo.owner : { name = var.github_owner, id = var.github_owner_id } }
  deployer_repository = { for role, repo in var.github_repositories : role => "${local.repository_owner[role].name}/${repo.name}" }

  # A `for` over a map visits keys in sorted order, so the condition string is
  # stable across plans.
  owner_repository_ids = { for role, repo in var.github_repositories : local.repository_owner[role].id => repo.id... }
  wif_owner_clauses    = [for owner_id, ids in local.owner_repository_ids : "assertion.repository_owner_id == '${owner_id}' && assertion.repository_id in ${jsonencode(ids)}"]
}

# The applier's project roles. Keep them in step with the resource types the
# stacks declare. The applier has no `roles/viewer`, so each `data` source that
# a stack reads at apply time needs its permission here too.
locals {
  applier_project_roles = [
    "roles/run.admin",                            # Cloud Run services + ingestion jobs (dcp, ai, website)
    "roles/iam.serviceAccountAdmin",              # create/manage service accounts (all stacks)
    "roles/iam.serviceAccountUser",               # actAs runtime SAs when deploying Run/Workflows
    "roles/resourcemanager.projectIamAdmin",      # project-level IAM bindings (foundation, dcp)
    "roles/iam.roleAdmin",                        # custom project roles — projectIamAdmin binds them but cannot create or read them (apis)
    "roles/iam.workloadIdentityPoolAdmin",        # WIF pool/provider (foundation)
    "roles/artifactregistry.admin",               # Artifact Registry repo (foundation, dcp)
    "roles/secretmanager.admin",                  # secrets + versions + IAM (dcp, ai, website)
    "roles/storage.admin",                        # GCS buckets + terraform state (dcp bucket, state)
    "roles/spanner.admin",                        # Spanner instance + database (dcp)
    "roles/cloudsql.admin",                       # Cloud SQL instance + databases + users (website datasets instance, dcp datasets db)
    "roles/workflows.admin",                      # ingestion Cloud Workflow (dcp)
    "roles/redis.admin",                          # Memorystore Redis — only when enable_redis=true (dcp)
    "roles/serviceusage.serviceUsageAdmin",       # enable project APIs (all stacks)
    "roles/serviceusage.apiKeysAdmin",            # google_apikeys_key: Maps API key (dcp auth module)
    "roles/bigquery.connectionAdmin",             # google_bigquery_connection (dcp spanner federation)
    "roles/bigquery.resourceAdmin",               # google_bigquery_reservation + assignment (dcp)
    "roles/bigquery.jobUser",                     # data.google_bigquery_default_service_account (dcp spanner federation)
    "roles/bigquery.dataOwner",                   # google_bigquery_dataset (pipelines)
    "roles/compute.networkAdmin",                 # consumer PSC network VPC + subnetwork + address + forwarding rule (website, dcp)
    "roles/compute.loadBalancerAdmin",            # serverless NEG create/delete, which networkAdmin only reads (edge)
    "roles/compute.securityAdmin",                # Cloud Armor security policy create/update/delete (edge)
    "roles/certificatemanager.editor",            # DNS authorization, managed certificate, certificate map + entries (edge)
    "roles/dns.admin",                            # consumer PSC DNS zone + record set (apis, website)
    "roles/cloudtasks.queueAdmin",                # google_cloud_tasks_queue (apis datasets worker dispatch)
    "roles/cloudscheduler.admin",                 # google_cloud_scheduler_job (apis graph release tick)
    "roles/logging.configWriter",                 # google_logging_metric (apis graph release alerts)
    "roles/monitoring.alertPolicyEditor",         # google_monitoring_alert_policy (apis graph release alerts)
    "roles/monitoring.notificationChannelEditor", # google_monitoring_notification_channel (foundation Gemini budget)
    "roles/monitoring.uptimeCheckConfigEditor",   # google_monitoring_uptime_check_config (website docs corpus check)
  ]
}

# The state prefixes the planner may read, for the stacks of every environment.
# Kept in step with the stack directories by hand. edge-logs is left out because
# no pull-request plan runs it (plan-prod.yml, "Apply-only stacks").
locals {
  state_bucket_stacks = ["foundation", "ai", "apis", "website", "dcp", "platform", "pipelines", "edge", "telemetry"]
}

# Read-only plan on pull requests. In prod a planner job runs pull-request code
# on the main ref, so its binding also names the `plan` environment, which the
# applier's never does.
module "planner" {
  source = "../../modules/github-deployer"

  project_id     = var.project_id
  project_number = data.google_project.this.number
  pool_id        = google_iam_workload_identity_pool.github.workload_identity_pool_id
  repository     = local.deployer_repository["infra"]
  repository_id  = var.github_repositories["infra"].id

  account_id   = "dfo-infra-planner"
  display_name = "dfo-infra Terraform planner (CI)"
  # securityReviewer adds the `*.getIamPolicy` reads that refreshing IAM
  # bindings needs, and serviceUsageConsumer the `serviceusage.services.use`
  # that the dcp stack's bucket read needs under user-project-override. All are
  # read-only.
  project_roles                = ["roles/viewer", "roles/iam.securityReviewer", "roles/serviceusage.serviceUsageConsumer"]
  state_bucket                 = var.state_bucket
  state_bucket_role            = "roles/storage.objectViewer"
  state_bucket_object_prefixes = [for stack in local.state_bucket_stacks : "terraform/state/${var.namespace}/${stack}/"]
  wif_environment              = var.planner_wif_environment
  wif_ref                      = var.planner_wif_ref

  # On a new project nothing else orders the account after iam.googleapis.com:
  # `pool_id` chains only the WIF binding.
  depends_on = [google_project_service.apis]
}

# Neither roles/viewer nor iam.securityReviewer has storage.managedFolders.get,
# which a plan needs to refresh a managed folder (pipelines). The predefined
# roles that have it also read every object.
resource "google_project_iam_custom_role" "planner_managed_folder_reader" {
  project     = var.project_id
  role_id     = "plannerManagedFolderReader"
  title       = "Planner managed folder reader"
  description = "storage.managedFolders.get, for refreshing managed folders in a plan."
  permissions = ["storage.managedFolders.get"]
}

resource "google_project_iam_member" "planner_managed_folder_reader" {
  project = var.project_id
  role    = google_project_iam_custom_role.planner_managed_folder_reader.id
  member  = module.planner.member
}

# roles/viewer cannot read secret versions. The dcp stack reads this hand-made
# secret through a data source (infra/stacks/dcp/dfo.tf). The applier already
# has roles/secretmanager.admin.
resource "google_secret_manager_secret_iam_member" "dc_key_planner" {
  secret_id = "projects/${var.project_id}/secrets/dc-api-key"
  role      = "roles/secretmanager.secretAccessor"
  member    = module.planner.member
}

# The same grant on each stack's hand-made principals secret, which the planner
# reads to plan that stack. scripts/bootstrap-principals.sh makes the same
# grant, since a stack's first plan can run before this one applies.
locals {
  principals_secrets = [for stack in var.principals_secret_stacks : "${var.namespace}-${stack}-principals"]
}

resource "google_secret_manager_secret_iam_member" "principals_planner" {
  for_each = toset(local.principals_secrets)

  secret_id = "projects/${var.project_id}/secrets/${each.key}"
  role      = "roles/secretmanager.secretAccessor"
  member    = module.planner.member
}

# Read from a hand-made secret, which scripts/bootstrap-principals.sh writes.
module "principals" {
  source = "../../modules/principals-secret"

  project_id = var.project_id
  namespace  = var.namespace
  stack      = "foundation"
}

locals {
  principals = module.principals.principals
}

# No state_bucket grant: roles/storage.admin already covers the state bucket.
# The binding is pinned to this environment's branch and to the environment that
# apply-stack.yml declares.
module "applier" {
  source = "../../modules/github-deployer"

  project_id     = var.project_id
  project_number = data.google_project.this.number
  pool_id        = google_iam_workload_identity_pool.github.workload_identity_pool_id
  repository     = local.deployer_repository["infra"]
  repository_id  = var.github_repositories["infra"].id

  account_id      = "dfo-infra-applier"
  display_name    = "dfo-infra Terraform applier (CI)"
  project_roles   = local.applier_project_roles
  wif_environment = var.applier_wif_environment
  wif_ref         = var.applier_wif_ref

  depends_on = [google_project_service.apis]
}

# Lets people read database state (a pg_database ACL, a role's grants) through
# the Cloud SQL Data API. The applier has the only Postgres login on the shared
# instance, which is PSC-only with no route from a laptop. roles/owner lacks
# iam.serviceAccounts.getAccessToken, so an owner needs this binding too.
#
# It reaches everything in `applier_project_roles`, close to the whole project,
# so it belongs only to people who can already grant themselves those roles.
#
# Calls made with a minted token log under the applier's principalEmail, as CI's
# do. An auditor must read authenticationInfo.serviceAccountDelegationInfo to
# tell a person from a pipeline.
resource "google_service_account_iam_member" "applier_impersonator" {
  for_each = toset(nonsensitive(keys(local.principals.applier_impersonators)))

  service_account_id = module.applier.name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = local.principals.applier_impersonators[each.key]
}

# The resource above and the five ingestion operator resources below were keyed
# by member string. Forgetting the old state entries leaves the live bindings in
# place, and the label-keyed resources re-create the same ones, which IAM
# accepts as no change.
removed {
  from = google_service_account_iam_member.applier_impersonators
  lifecycle {
    destroy = false
  }
}

# The ai stack grants Cloud Run access on the service itself.
module "ai_deployer" {
  source = "../../modules/github-deployer"

  project_id     = var.project_id
  project_number = data.google_project.this.number
  pool_id        = google_iam_workload_identity_pool.github.workload_identity_pool_id
  repository     = local.deployer_repository["ai"]
  repository_id  = var.github_repositories["ai"].id

  account_id      = "dfo-ai-deployer"
  display_name    = "dfo-ai image deployer (CI)"
  project_roles   = []
  wif_environment = var.github_repositories["ai"].deploy_environment
  wif_ref         = "refs/heads/${var.github_repositories["ai"].deploy_branch}"
  artifact_registry_repositories = [{
    repository_id = google_artifact_registry_repository.datacommons.repository_id
    location      = google_artifact_registry_repository.datacommons.location
    role          = "roles/artifactregistry.writer"
  }]

  depends_on = [google_project_service.apis]
}

# dcp's Cloud Run service is created inside the pinned upstream module, which
# leaves nowhere to put `lifecycle.ignore_changes`, so only a `terraform apply`
# can change its image. dfo-dcp's CI pushes the image and opens a pin pull
# request, and the applier runs the apply, so this account needs no
# run.developer and no actAs.
module "dcp_deployer" {
  source = "../../modules/github-deployer"

  project_id     = var.project_id
  project_number = data.google_project.this.number
  pool_id        = google_iam_workload_identity_pool.github.workload_identity_pool_id
  repository     = local.deployer_repository["dcp"]
  repository_id  = var.github_repositories["dcp"].id

  account_id      = "dfo-dcp-deployer"
  display_name    = "dfo-dcp image builder (CI)"
  project_roles   = []
  wif_environment = var.github_repositories["dcp"].deploy_environment
  wif_ref         = "refs/heads/${var.github_repositories["dcp"].deploy_branch}"
  artifact_registry_repositories = [
    {
      repository_id = google_artifact_registry_repository.datacommons.repository_id
      location      = google_artifact_registry_repository.datacommons.location
      role          = "roles/artifactregistry.writer"
    },
    {
      repository_id = google_artifact_registry_repository.dcp_build_cache.repository_id
      location      = google_artifact_registry_repository.dcp_build_cache.location
      role          = "roles/artifactregistry.writer"
    },
  ]

  depends_on = [google_project_service.apis]
}

# The apis stack grants Cloud Run access on its service and Jobs, and actAs on
# their runtime accounts.
module "apis_deployer" {
  source = "../../modules/github-deployer"

  project_id     = var.project_id
  project_number = data.google_project.this.number
  pool_id        = google_iam_workload_identity_pool.github.workload_identity_pool_id
  repository     = local.deployer_repository["apis"]
  repository_id  = var.github_repositories["apis"].id

  account_id      = "dfo-apis-deployer"
  display_name    = "dfo-apis image deployer (CI)"
  project_roles   = []
  wif_environment = var.github_repositories["apis"].deploy_environment
  wif_ref         = "refs/heads/${var.github_repositories["apis"].deploy_branch}"
  artifact_registry_repositories = [{
    repository_id = google_artifact_registry_repository.datacommons.repository_id
    location      = google_artifact_registry_repository.datacommons.location
    role          = "roles/artifactregistry.writer"
  }]

  depends_on = [google_project_service.apis]
}

# Dev's `dev` environment deploys on every push with no review. This account
# reaches only the website's service and migrate Job (granted in the website
# stack) and its Artifact Registry repository.
module "website_deployer" {
  source = "../../modules/github-deployer"

  project_id     = var.project_id
  project_number = data.google_project.this.number
  pool_id        = google_iam_workload_identity_pool.github.workload_identity_pool_id
  repository     = local.deployer_repository["website"]
  repository_id  = var.github_repositories["website"].id

  account_id      = var.website_deployer_account_id
  display_name    = "dfo-website ${var.github_repositories["website"].deploy_environment} image deployer (CI)"
  project_roles   = []
  wif_environment = var.github_repositories["website"].deploy_environment
  wif_ref         = "refs/heads/${var.github_repositories["website"].deploy_branch}"
  artifact_registry_repositories = [{
    repository_id = google_artifact_registry_repository.website.repository_id
    location      = google_artifact_registry_repository.website.location
    role          = "roles/artifactregistry.writer"
  }]

  depends_on = [google_project_service.apis]
}

moved {
  from = google_artifact_registry_repository.website_staging
  to   = google_artifact_registry_repository.website
}

moved {
  from = module.website_staging_deployer
  to   = module.website_deployer
}

# The site QA repository's Firebase deploy, on every push to main. The tracker
# exists only in dev, so the account exists only where `github_repositories`
# lists `site_qa`.
module "site_qa_deployer" {
  count  = contains(keys(var.github_repositories), "site_qa") ? 1 : 0
  source = "../../modules/github-deployer"

  project_id     = var.project_id
  project_number = data.google_project.this.number
  pool_id        = google_iam_workload_identity_pool.github.workload_identity_pool_id
  repository     = local.deployer_repository["site_qa"]
  repository_id  = var.github_repositories["site_qa"].id

  account_id   = "dfo-site-qa-deployer"
  display_name = "dfo-site-qa Firebase deployer (CI)"
  project_roles = [
    "roles/firebasehosting.admin",             # upload and release Hosting versions
    "roles/firebaserules.admin",               # release firestore.rules
    "roles/datastore.indexAdmin",              # deploy firestore.indexes.json
    "roles/serviceusage.serviceUsageConsumer", # firebase-tools checks the Firestore API is enabled
  ]
  wif_ref = "refs/heads/main"

  depends_on = [google_project_service.apis]
}

# Grants for the people who run Dagster ingestion. Dagster starts the dcp
# workflow as the workflow's service account, stages import bundles in the
# artifacts bucket, and reads Spanner to check what landed. The dcp stack
# applies after this one, so its names arrive as variables, and the secret's
# `ingestion_operators` object stays empty until dcp exists.
locals {
  ingestion_operators = toset(nonsensitive(keys(local.principals.ingestion_operators)))
}

resource "google_service_account_iam_member" "ingestion_workflow_token_creator" {
  for_each = local.ingestion_operators

  service_account_id = "projects/${var.project_id}/serviceAccounts/${var.ingestion_workflow_service_account_email}"
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = local.principals.ingestion_operators[each.key]

  lifecycle {
    precondition {
      condition     = var.ingestion_workflow_service_account_email != null
      error_message = "The foundation principals secret lists ingestion_operators, so ingestion_workflow_service_account_email must be too."
    }
  }
}

resource "google_storage_bucket_iam_member" "ingestion_artifacts_writer" {
  for_each = local.ingestion_operators

  bucket = var.ingestion_artifacts_bucket_name
  role   = "roles/storage.objectUser"
  member = local.principals.ingestion_operators[each.key]

  lifecycle {
    precondition {
      condition     = var.ingestion_artifacts_bucket_name != null
      error_message = "The foundation principals secret lists ingestion_operators, so ingestion_artifacts_bucket_name must be too."
    }
  }
}

# The provider has no IAM resource for one workflow, so the grant is
# project-wide. The ingestion workflow is the only one in the project.
resource "google_project_iam_member" "ingestion_workflow_invoker" {
  for_each = local.ingestion_operators

  project = var.project_id
  role    = "roles/workflows.invoker"
  member  = local.principals.ingestion_operators[each.key]
}

# Read access to follow a run. serviceUsageConsumer lets an operator's gcloud
# and client libraries bill their API calls to this project.
locals {
  ingestion_operator_viewer_roles = [
    "roles/workflows.viewer",
    "roles/storage.bucketViewer",
    "roles/logging.viewer",
    "roles/run.viewer",
    "roles/batch.jobsViewer",
    "roles/spanner.viewer",
    "roles/dataflow.viewer",
    "roles/monitoring.viewer",
    "roles/serviceusage.serviceUsageConsumer",
  ]
}

resource "google_project_iam_member" "ingestion_viewer" {
  for_each = {
    for pair in setproduct(local.ingestion_operators, local.ingestion_operator_viewer_roles) :
    "${pair[0]} ${pair[1]}" => { label = pair[0], role = pair[1] }
  }

  project = var.project_id
  role    = each.value.role
  member  = local.principals.ingestion_operators[each.value.label]
}

resource "google_spanner_database_iam_member" "ingestion_database_reader" {
  for_each = local.ingestion_operators

  instance = var.ingestion_spanner_instance_id
  database = var.ingestion_spanner_database_id
  role     = "roles/spanner.databaseReader"
  member   = local.principals.ingestion_operators[each.key]

  lifecycle {
    precondition {
      condition     = var.ingestion_spanner_instance_id != null && var.ingestion_spanner_database_id != null
      error_message = "The foundation principals secret lists ingestion_operators, so ingestion_spanner_instance_id and ingestion_spanner_database_id must be too."
    }
  }
}

removed {
  from = google_service_account_iam_member.ingestion_operator_workflow_token_creator
  lifecycle {
    destroy = false
  }
}

removed {
  from = google_storage_bucket_iam_member.ingestion_operator_artifacts_writer
  lifecycle {
    destroy = false
  }
}

removed {
  from = google_project_iam_member.ingestion_operator_workflow_invoker
  lifecycle {
    destroy = false
  }
}

removed {
  from = google_project_iam_member.ingestion_operator_viewer
  lifecycle {
    destroy = false
  }
}

removed {
  from = google_spanner_database_iam_member.ingestion_operator_database_reader
  lifecycle {
    destroy = false
  }
}
