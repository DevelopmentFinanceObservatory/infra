# The verify principal is a bearer value the telemetry stack's replay Job
# mounts. The API admits that Job by its service account and the `verify` grant
# (principal_accounts.tf) and does not mount this secret.
# This stack applies before `telemetry`, which `apply.yml` does by listing it
# as a producer stack. The replay Job reads the secret by id, and its accessor
# grant fails while the secret does not exist.

locals {
  # Single counter for the write-only pair below. The ephemeral value
  # regenerates every plan but only reaches the secret version when this
  # number changes. Bump it to rotate.
  verify_principal_version = 1
}

# Alphanumeric only, so the value drops into the `x-dfo-principal` header, a
# curl command, or an env file with no escaping anywhere.
ephemeral "random_password" "verify_principal" {
  length  = 48
  special = false
}

resource "google_secret_manager_secret" "verify_principal" {
  secret_id = "${var.namespace}-verify-principal"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "verify_principal" {
  secret                 = google_secret_manager_secret.verify_principal.id
  secret_data_wo         = ephemeral.random_password.verify_principal.result
  secret_data_wo_version = local.verify_principal_version

  lifecycle {
    # A counter bump replaces this resource, and the replacement must exist
    # before the old version is destroyed, so `latest` always resolves.
    create_before_destroy = true
  }
}
