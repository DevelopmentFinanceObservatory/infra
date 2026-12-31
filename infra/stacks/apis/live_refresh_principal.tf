# The live-refresh principal is the bearer value that gates dfo-ai's
# `POST /api/studio/refresh`, which takes it as `Authorization: Bearer <value>`.
# The ai service mounts it and does not start without it. The API admits
# first-party callers by their service account (principal_accounts.tf) and does
# not mount this secret.
# It is a separate value from `datasets_first_party_principal.tf`'s and from the
# ai stack's `STUDIO_API_TOKEN`, so each rotates independently.
# This stack applies before `ai`, which `apply.yml` does by listing it as a
# producer stack. The ai stack reads the secret by id, and a revision that
# mounts a secret that does not exist yet fails to start.

locals {
  # Single counter for the write-only pair below. The ephemeral value
  # regenerates every plan but only reaches the secret version when this
  # number changes. Bump it to rotate.
  live_refresh_principal_version = 1
}

# Alphanumeric only, so the value drops into the `x-dfo-principal` header, a
# bearer token, a curl command, or an env file with no escaping anywhere.
ephemeral "random_password" "live_refresh_principal" {
  length  = 48
  special = false
}

resource "google_secret_manager_secret" "live_refresh_principal" {
  secret_id = "${var.namespace}-live-refresh-principal"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "live_refresh_principal" {
  secret                 = google_secret_manager_secret.live_refresh_principal.id
  secret_data_wo         = ephemeral.random_password.live_refresh_principal.result
  secret_data_wo_version = local.live_refresh_principal_version

  lifecycle {
    # A counter bump replaces this resource, and the replacement must exist
    # before the old version is destroyed, so `latest` always resolves.
    create_before_destroy = true
  }
}

# People who call the route from a laptop, or set the value in a local `.env`,
# read it from Secret Manager, and each grant is scoped to this one secret.
resource "google_secret_manager_secret_iam_member" "live_refresh_principal_readers" {
  for_each  = toset(var.live_refresh_principal_readers)
  secret_id = google_secret_manager_secret.live_refresh_principal.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = each.value
}
