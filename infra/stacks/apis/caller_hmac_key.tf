# The website's `/mcp` proxy and dfo-apis (`dfo_platform.caller`) both digest a
# client's address with this key, so logs, frame writers and per-caller
# allowances name one client by one `ip:<digest>`. Unset on the website, it
# sends no `x-dfo-caller`.
# This stack owns the key because it applies before the website, and a revision
# that mounts a missing secret fails to start.

locals {
  # Bump to rotate, which changes every visitor's caller identity (README.md).
  # The value changes on every plan but reaches the secret only when this number
  # changes.
  caller_hmac_key_version = 1
}

# Alphanumeric, so an env file needs no escaping.
ephemeral "random_password" "caller_hmac_key" {
  length  = 48
  special = false
}

resource "google_secret_manager_secret" "caller_hmac_key" {
  secret_id = "${var.namespace}-caller-hmac-key"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "caller_hmac_key" {
  secret                 = google_secret_manager_secret.caller_hmac_key.id
  secret_data_wo         = ephemeral.random_password.caller_hmac_key.result
  secret_data_wo_version = local.caller_hmac_key_version

  lifecycle {
    # The new version must exist before the old one goes, since this stack pins
    # its version.
    create_before_destroy = true
  }
}

resource "google_secret_manager_secret_iam_member" "caller_hmac_key_readers" {
  for_each  = toset(var.caller_hmac_key_readers)
  secret_id = google_secret_manager_secret.caller_hmac_key.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = each.value
}
