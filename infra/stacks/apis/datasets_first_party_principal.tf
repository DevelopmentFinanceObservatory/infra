# The value that the publish door (`datasets_api.doors.publish`) compares
# `x-dfo-principal` with. Unset, the door refuses every caller. Whoever learns
# it can publish. With `var.allow_unauthenticated` false, that also needs an
# invoker grant ("Caller authentication" in the README).

locals {
  # Bump to rotate. The value changes on every plan but reaches the secret only
  # when this number changes.
  datasets_first_party_principal_version = 1
}

# Alphanumeric, so a header, a command or an env file needs no escaping.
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
    # The new version must exist before the old one goes, since this stack pins
    # its version.
    create_before_destroy = true
  }
}

resource "google_secret_manager_secret_iam_member" "datasets_first_party_principal_readers" {
  for_each  = toset(var.datasets_first_party_principal_readers)
  secret_id = google_secret_manager_secret.datasets_first_party_principal.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = each.value
}
