variable "token_verify_keys_version" {
  description = "Numeric Secret Manager version of the environment's public ES256 JWKS. Null leaves token verification unconfigured."
  type        = string
  default     = null

  validation {
    condition     = var.token_verify_keys_version == null || can(regex("^[1-9][0-9]*$", var.token_verify_keys_version))
    error_message = "Set token_verify_keys_version to a published numeric Secret Manager version."
  }
}

resource "google_secret_manager_secret" "token_verify_keys" {
  secret_id = "${var.namespace}-token-verify-keys"

  replication {
    auto {}
  }
}

# In v2 this root creates the website's signing key container beside the
# verifier's. The value is published by hand, and the v2 website root reads the
# secret and grants its own runtime account access.
resource "google_secret_manager_secret" "isolated_token_signing_key" {
  count     = var.namespace == "dfo-v2" ? 1 : 0
  secret_id = "${var.namespace}-token-signing-key"

  replication {
    auto {}
  }
}

locals {
  token_keys_directory = "/var/run/dfo-tokens"
  token_keys_file      = "verify-keys.json"
  token_verify_env = var.token_verify_keys_version != null ? {
    DFO_TOKEN_ISSUER    = "https://${var.namespace}.tokens.developmentfinance.org"
    DFO_TOKEN_AUDIENCE  = "api.developmentfinance.org"
    DFO_TOKEN_KEYS_FILE = "${local.token_keys_directory}/${local.token_keys_file}"
  } : {}
  token_verify_mount = var.token_verify_keys_version != null ? {
    token-verify-keys = {
      secret_id  = google_secret_manager_secret.token_verify_keys.secret_id
      version    = var.token_verify_keys_version
      mount_path = local.token_keys_directory
      file_name  = local.token_keys_file
    }
  } : {}
}
