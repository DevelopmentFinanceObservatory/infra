# The datasets pin principal: a bearer value no running service mounts. The API
# admits first-party callers by their service account (principal_accounts.tf).
# The secret stays until a change of its own removes it, since a deleted secret
# version cannot be restored.

locals {
  # Single counter for the write-only pair below. The ephemeral value
  # regenerates every plan but only reaches the secret version when this
  # number changes. Bump it to rotate.
  datasets_pin_principal_version = 1
}

# Alphanumeric only, so the value drops into the `x-dfo-principal` header, a
# curl command, or an env file with no escaping anywhere.
ephemeral "random_password" "datasets_pin_principal" {
  length  = 48
  special = false
}

resource "google_secret_manager_secret" "datasets_pin_principal" {
  secret_id = "${var.namespace}-datasets-pin-principal"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "datasets_pin_principal" {
  secret                 = google_secret_manager_secret.datasets_pin_principal.id
  secret_data_wo         = ephemeral.random_password.datasets_pin_principal.result
  secret_data_wo_version = local.datasets_pin_principal_version

  lifecycle {
    # A counter bump replaces this resource, and the replacement must exist
    # before the old version is destroyed, so `latest` always resolves.
    create_before_destroy = true
  }
}

# Each grant is scoped to this one secret.
resource "google_secret_manager_secret_iam_member" "datasets_pin_principal_readers" {
  for_each  = toset(var.datasets_pin_principal_readers)
  secret_id = google_secret_manager_secret.datasets_pin_principal.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = each.value
}
