# The website's side of the API's own address (infra/dfo-v2/edge) and of the
# API checking keys itself. All of it is off by default.

variable "apis_public_address" {
  description = "search_api_base is the API's own address, so each /v2 call carries this site's service account token for the API to check (APIS_PUBLIC_ADDRESS)."
  type        = bool
  default     = false

  validation {
    condition     = !var.apis_public_address || (startswith(var.search_api_base, "https://") && !endswith(var.search_api_base, ".run.app"))
    error_message = "Set search_api_base to the API's own HTTPS address with apis_public_address."
  }
}

variable "apis_id_token_audience" {
  description = "Audience of the Google ID token this service sends the API (APIS_ID_TOKEN_AUDIENCE): the API's Cloud Run origin, the same as datasets_service_token_audience in the apis stack, which refuses any other."
  type        = string
  default     = null

  validation {
    condition     = (var.apis_id_token_audience != null) == var.apis_public_address
    error_message = "Set apis_id_token_audience with apis_public_address, and only then."
  }

  validation {
    condition     = var.apis_id_token_audience == null || can(regex("^https://${var.namespace}-apis-[a-z0-9.-]+\\.run\\.app$", var.apis_id_token_audience))
    error_message = "Use the API service's bare Cloud Run HTTPS origin."
  }
}

variable "apis_access_secret_ids" {
  description = "Secret Manager ids of the Cloudflare Access service token that opens the API's address to this site. Both secrets are made by hand from the api_access_tokens output of infra/dfo-prod/edge. Null sends none."
  type = object({
    client_id     = string
    client_secret = string
  })
  default = null

  validation {
    condition     = var.apis_access_secret_ids == null || var.apis_public_address
    error_message = "The Access token is sent to the API's own address, so set apis_public_address with it."
  }
}

variable "api_key_introspection_accounts" {
  description = "Service accounts that may ask this site which account an API key belongs to: the API's runtime account. Empty leaves the route answering 404."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition = alltrue([
      for email in var.api_key_introspection_accounts :
      can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]@[a-z0-9-]+\\.iam\\.gserviceaccount\\.com$", email))
    ])
    error_message = "List service account emails."
  }

  # A key sent straight to the API can create components too (see
  # visitor_tokens_enabled in var.website_v2).
  validation {
    condition     = length(var.api_key_introspection_accounts) == 0 || var.website_v2.component_accounts_enabled
    error_message = "Answering for API keys requires component accounts, so that deleting an account removes its components."
  }
}

variable "api_keys_upstream_enabled" {
  description = "Send the caller's API key on to the API, which then counts each metered request that reaches it, and read the usage this site shows from it (V2_API_KEYS_UPSTREAM_ENABLED). A response Cloudflare serves from its cache is not counted. The API needs its api_keys variable set first."
  type        = bool
  default     = false

  validation {
    condition     = !var.api_keys_upstream_enabled || length(var.api_key_introspection_accounts) > 0
    error_message = "The API asks this site about each key it is sent, so name its runtime account in api_key_introspection_accounts."
  }
}

locals {
  # How this site's service and its Jobs reach the API's own address.
  public_apis_call_env = var.apis_public_address ? {
    APIS_PUBLIC_ADDRESS    = "true"
    APIS_ID_TOKEN_AUDIENCE = var.apis_id_token_audience
  } : {}
  public_apis_env = merge(
    local.public_apis_call_env,
    var.api_keys_upstream_enabled ? { V2_API_KEYS_UPSTREAM_ENABLED = "true" } : {},
    length(var.api_key_introspection_accounts) == 0 ? {} : {
      API_KEY_INTROSPECTION_ACCOUNTS = join(",", var.api_key_introspection_accounts)
      API_KEY_INTROSPECTION_AUDIENCE = var.website_url
    },
  )
  public_apis_secret_env = merge([
    for ids in var.apis_access_secret_ids[*] : {
      APIS_ACCESS_CLIENT_ID     = { secret_id = ids.client_id }
      APIS_ACCESS_CLIENT_SECRET = { secret_id = ids.client_secret }
    }
  ]...)
}

# Where the site is private, Cloud Run checks the same token before the route
# does.
resource "google_cloud_run_v2_service_iam_member" "api_key_introspection_invoker" {
  for_each = toset(var.api_key_introspection_accounts)
  project  = var.project_id
  location = var.region
  name     = module.website_service.service_name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${each.value}"
}
