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

variable "datasets_principal_source" {
  description = "Authority for Datasets and Presentation grants. Compare every configured workload grant in secret mode before changing to account mode."
  type        = string
  default     = "secret"

  validation {
    condition = (
      var.datasets_principal_source == "secret" ||
      (var.datasets_principal_source == "account" && var.datasets_service_token_audience != null)
    )
    error_message = "Use secret or account. Account mode requires datasets_service_token_audience."
  }
}

variable "isolated_service_accounts" {
  description = "Dedicated v2 project workload accounts. Only the website may perform component account operations or read the token signing key."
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
      (var.namespace == "dfo-v2" && !var.use_dev_mixer && !var.allow_unauthenticated &&
        alltrue([
          for email in values(var.isolated_service_accounts) :
          email == null || can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]@${var.project_id}\\.iam\\.gserviceaccount\\.com$", email))
        ]) &&
        length(distinct(compact(values(var.isolated_service_accounts)))) == length(compact(values(var.isolated_service_accounts)))
      )
    )
    error_message = "Set distinct workload accounts in this project only on private v2 with replay's dev mixer disabled."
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
  datasets_grant_accounts = {
    publish = sort(distinct(compact(concat([local.datasets_ai_account], local.datasets_workload_readers.publish))))
    pin     = sort(distinct(compact(concat([local.datasets_website_account], local.datasets_workload_readers.pin))))
    refresh = sort(distinct(compact(concat([local.datasets_ai_account, local.datasets_website_account], local.datasets_workload_readers.refresh))))
    verify  = compact([local.datasets_replay_account])
    # The legacy import Job uses the same identity as the website. Retire
    # the Job and its bearer-only route before switching workload authority.
    share_import       = []
    component_accounts = compact([local.datasets_website_account])
  }
  datasets_service_token_env = var.datasets_service_token_audience == null ? {} : {
    DATASETS_PRINCIPAL_SOURCE       = var.datasets_principal_source
    DATASETS_PRINCIPAL_ACCOUNTS     = jsonencode(local.datasets_grant_accounts)
    DATASETS_SERVICE_TOKEN_AUDIENCE = var.datasets_service_token_audience
  }
}

# The dev and prod caller stacks own their own invoker grants. The isolated
# stack can add narrowly scoped grants to its explicitly supplied accounts.
resource "google_cloud_run_v2_service_iam_member" "isolated_service_invoker" {
  for_each = toset(compact(values(var.isolated_service_accounts)))
  project  = var.project_id
  location = var.region
  name     = module.apis_service.service_name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${each.value}"
}

resource "google_secret_manager_secret_iam_member" "isolated_website_signing_key" {
  count     = var.isolated_service_accounts.website == null ? 0 : 1
  project   = var.project_id
  secret_id = google_secret_manager_secret.isolated_token_signing_key[0].secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${var.isolated_service_accounts.website}"
}
