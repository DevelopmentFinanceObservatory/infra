variable "token_signing_key_version" {
  description = "Numeric Secret Manager version of this website's ES256 private JWK. Null leaves signing unconfigured."
  type        = string
  default     = null

  validation {
    condition     = var.token_signing_key_version == null || can(regex("^[1-9][0-9]*$", var.token_signing_key_version))
    error_message = "Set token_signing_key_version to a published numeric Secret Manager version."
  }
}

resource "google_secret_manager_secret" "token_signing_key" {
  secret_id = "${var.namespace}-token-signing-key"

  replication {
    auto {}
  }
}

locals {
  token_signing_env = var.token_signing_key_version != null ? {
    DFO_TOKEN_ISSUER   = "https://${var.namespace}.tokens.developmentfinance.org"
    DFO_TOKEN_AUDIENCE = "api.developmentfinance.org"
  } : {}
  token_signing_secret = var.token_signing_key_version != null ? {
    DFO_TOKEN_SIGNING_KEY = {
      secret_id = google_secret_manager_secret.token_signing_key.secret_id
      version   = var.token_signing_key_version
    }
  } : {}
}
