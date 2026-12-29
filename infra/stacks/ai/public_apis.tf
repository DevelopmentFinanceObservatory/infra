# The AI service's side of the API's own address (infra/dfo-v2/edge), off by
# default. The website's is infra/stacks/website/public_apis.tf.

variable "apis_public_address" {
  description = "dfo_apis_url is the API's own address, so each call carries this service's account token for the API to check (APIS_PUBLIC_ADDRESS)."
  type        = bool
  default     = false

  validation {
    condition     = !var.apis_public_address || (startswith(var.dfo_apis_url, "https://") && !endswith(var.dfo_apis_url, ".run.app"))
    error_message = "Set dfo_apis_url to the API's own HTTPS address with apis_public_address."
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
  description = "Secret Manager ids of the Cloudflare Access service token that opens the API's address to this service. Both secrets are made by hand from the api_access_tokens output of infra/dfo-prod/edge. Null sends none."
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

locals {
  public_apis_env = var.apis_public_address ? {
    APIS_PUBLIC_ADDRESS    = "true"
    APIS_ID_TOKEN_AUDIENCE = var.apis_id_token_audience
  } : {}
  public_apis_secret_env = merge([
    for ids in var.apis_access_secret_ids[*] : {
      APIS_ACCESS_CLIENT_ID     = { secret_id = ids.client_id }
      APIS_ACCESS_CLIENT_SECRET = { secret_id = ids.client_secret }
    }
  ]...)
}
