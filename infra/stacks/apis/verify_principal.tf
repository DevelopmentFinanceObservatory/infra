# The value with dfo-apis's `verify` grant (`x-dfo-principal`). It opens `POST
# /api/datasets/analysis` with `verify` set, which recomputes a stored frame and
# stores nothing, and `GET /api/presentation/share-sample`. Unset, both refuse
# every caller. The telemetry stack's replay Job is the only caller.
# It is separate from every other principal because the sample names share ids,
# which no other caller should read. Whoever learns it reaches both routes. With
# `var.allow_unauthenticated` false, that also needs an invoker grant.
# This stack applies before `telemetry`, whose accessor grant fails while the
# secret does not exist.

locals {
  # Bump to rotate. The value changes on every plan but reaches the secret only
  # when this number changes.
  verify_principal_version = 1
}

# Alphanumeric, so a header, a command or an env file needs no escaping.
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
    # The new version must exist before the old one goes, since this stack pins
    # its version.
    create_before_destroy = true
  }
}
