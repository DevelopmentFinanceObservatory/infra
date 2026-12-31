variable "datasets_service_token_audience" {
  description = "Cloud Run API origin the callers use as their Google ID token audience. Set it before comparison in secret mode. Null disables service-account observation."
  type        = string
  default     = null

  validation {
    condition = var.datasets_service_token_audience == null || (
      can(regex("^https://${var.namespace}-apis-[a-z0-9.-]+\\.run\\.app$", var.datasets_service_token_audience))
    )
    error_message = "Use the API service's bare Cloud Run HTTPS origin as the service-token audience."
  }
}

variable "isolated_service_accounts" {
  description = "The v2 project's workload accounts, which hold the application grants under account authority. Only the website may perform component account operations. Registering an account grants it no IAM role, except the replay account's invoker role."
  type = object({
    website = optional(string)
    ai      = optional(string)
    replay  = optional(string)
  })
  default  = {}
  nullable = false

  validation {
    condition = (
      alltrue([for email in values(var.isolated_service_accounts) : email == null]) ||
      (var.namespace == "dfo-v2" && !var.allow_unauthenticated &&
        alltrue([
          for email in values(var.isolated_service_accounts) :
          email == null || can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]@${var.project_id}\\.iam\\.gserviceaccount\\.com$", email))
        ]) &&
        length(distinct(compact(values(var.isolated_service_accounts)))) == length(compact(values(var.isolated_service_accounts)))
      )
    )
    error_message = "Set distinct workload accounts in this project only on private v2."
  }
}

locals {
  # Match the cloud-run-service account id and the website's staging tier.
  website_runtime_name = var.namespace == "dfo-dev" ? "dfo-dev-website-staging" : "${var.namespace}-website"
  workload_domain      = "@${var.project_id}.iam.gserviceaccount.com"
  datasets_website_account = var.namespace == "dfo-v2" ? var.isolated_service_accounts.website : (
    "${substr("${local.website_runtime_name}-run", 0, 30)}${local.workload_domain}"
  )
  datasets_ai_account = var.namespace == "dfo-v2" ? var.isolated_service_accounts.ai : (
    "${substr("${var.namespace}-ai-run", 0, 30)}${local.workload_domain}"
  )
  datasets_replay_account = var.namespace == "dfo-v2" ? var.isolated_service_accounts.replay : (
    var.namespace == "dfo-prod" ? "${var.namespace}-analytics-replay${local.workload_domain}" : null
  )

  # Without `publish` the nightly's questions count against a guest's limits.
  datasets_eval_account = var.namespace == "dfo-dev" ? "dfo-dev-apis-eval-nightly${local.workload_domain}" : null

  # The legacy extra readers can include individual people and groups.
  # Only service account members in this environment can carry grants.
  datasets_workload_readers = {
    for grant, members in {
      publish = var.datasets_first_party_principal_readers
      pin     = var.datasets_pin_principal_readers
      refresh = var.live_refresh_principal_readers
      } : grant => [
      for member in members : trimprefix(member, "serviceAccount:")
      if startswith(member, "serviceAccount:") && endswith(member, local.workload_domain)
    ]
  }
  datasets_grant_accounts = merge({
    publish = sort(distinct(compact(concat([local.datasets_ai_account, local.datasets_eval_account], local.datasets_workload_readers.publish))))
    pin     = sort(distinct(compact(concat([local.datasets_website_account], local.datasets_workload_readers.pin))))
    refresh = sort(distinct(compact(concat([local.datasets_ai_account, local.datasets_website_account], local.datasets_workload_readers.refresh))))
    verify  = compact([local.datasets_replay_account])
    # The legacy import Job uses the same identity as the website. Retire
    # the Job and its bearer-only route before switching workload authority.
    share_import       = []
    component_accounts = compact([local.datasets_website_account])
    }, {
    # The records readers return every member of a dataset, so an environment
    # gives them to one account at most.
    for namespace, account in {
      dfo-prod = "dfo-prod-analytics-topic-specs${local.workload_domain}"
      dfo-dev  = local.datasets_eval_account
    } : "records" => [account] if namespace == var.namespace
  })
  # The principal source and what account mode needs travel as one group, so a
  # container never holds the source without the audience and accounts.
  datasets_principal_env = merge(
    { DATASETS_PRINCIPAL_SOURCE = var.v2_settings.DATASETS_PRINCIPAL_SOURCE },
    var.datasets_service_token_audience == null ? {} : {
      DATASETS_PRINCIPAL_ACCOUNTS     = jsonencode(local.datasets_grant_accounts)
      DATASETS_SERVICE_TOKEN_AUDIENCE = var.datasets_service_token_audience
    },
  )
}

# The ai and website stacks own their runtime accounts' invoker grants on this
# service (ai_apis_invoker and website_apis_invoker) in every environment, and
# the website stack grants its account the token signing key with the service
# that mounts it. A second copy of either grant here would give one IAM
# binding two Terraform owners. No other v2 root holds the replay account, so
# its invoker grant sits here.
resource "google_cloud_run_v2_service_iam_member" "isolated_service_invoker" {
  for_each = toset(compact([var.isolated_service_accounts.replay]))
  project  = var.project_id
  location = var.region
  name     = module.apis_service.service_name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${each.value}"
}
