# The datasets first-party principal: a bearer value the ai stack mounts and its
# harness reads at start-up. The API admits first-party callers by their service
# account (principal_accounts.tf) and does not mount this secret.

locals {
  # Single counter for the write-only pair below. The ephemeral value
  # regenerates every plan but only reaches the secret version when this
  # number changes. Bump it to rotate.
  datasets_first_party_principal_version = 1
}

# Alphanumeric only, so the value drops into the `x-dfo-principal` header, a
# curl command, or an env file with no escaping anywhere.
ephemeral "random_password" "datasets_first_party_principal" {
  length  = 48
  special = false
}

resource "google_secret_manager_secret" "datasets_first_party_principal" {
  secret_id = "${var.namespace}-datasets-first-party-principal"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "datasets_first_party_principal" {
  secret                 = google_secret_manager_secret.datasets_first_party_principal.id
  secret_data_wo         = ephemeral.random_password.datasets_first_party_principal.result
  secret_data_wo_version = local.datasets_first_party_principal_version

  lifecycle {
    # A counter bump replaces this resource, and the replacement must exist
    # before the old version is destroyed, so `latest` always resolves.
    create_before_destroy = true
  }
}

# People who set the value in a local ai `.env` read it from Secret Manager, and
# each grant is scoped to this one secret.
resource "google_secret_manager_secret_iam_member" "datasets_first_party_principal_readers" {
  for_each  = toset(var.datasets_first_party_principal_readers)
  secret_id = google_secret_manager_secret.datasets_first_party_principal.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = each.value
}
