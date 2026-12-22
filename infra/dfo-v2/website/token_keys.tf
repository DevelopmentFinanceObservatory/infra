# Replaces the stack's token_keys.tf, which creates <namespace>-token-signing-key.
# In v2 the API root creates that secret (isolated_token_signing_key), so this
# root reads it. The service module grants the website runtime account access,
# as for every secret the service mounts.
variable "token_signing_key_version" {
  description = "Numeric Secret Manager version of this website's ES256 private JWK. Null leaves signing unconfigured."
  type        = string
  default     = null

  validation {
    condition     = var.token_signing_key_version == null || can(regex("^[1-9][0-9]*$", var.token_signing_key_version))
    error_message = "Set token_signing_key_version to a published numeric Secret Manager version."
  }
}

data "google_secret_manager_secret" "token_signing_key" {
  count     = var.token_signing_key_version == null ? 0 : 1
  secret_id = "${var.namespace}-token-signing-key"
}

locals {
  token_signing_env = var.token_signing_key_version != null ? {
    DFO_TOKEN_ISSUER   = "https://${var.namespace}.tokens.developmentfinance.org"
    DFO_TOKEN_AUDIENCE = "api.developmentfinance.org"
  } : {}
  token_signing_secret = var.token_signing_key_version != null ? {
    DFO_TOKEN_SIGNING_KEY = {
      secret_id = data.google_secret_manager_secret.token_signing_key[0].secret_id
      version   = var.token_signing_key_version
    }
  } : {}
}
