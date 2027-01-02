# The value that gates `PUT /api/presentation/shares/{share_id}/import`
# (`x-dfo-principal`), which the `website` stack's share migration Job calls.
# Unset, the route refuses every caller.
# It is separate from every other principal because the route creates shares
# under ids and creation times the caller chooses and spends no allowance, so it
# must be revocable alone. Whoever learns it reaches the route. With
# `var.allow_unauthenticated` false, that also needs an invoker grant.
# The route and this secret are removed once prod's shares are migrated.
# This stack applies before `website`, whose accessor grant fails while the
# secret does not exist.

locals {
  # Bump to rotate. The value changes on every plan but reaches the secret only
  # when this number changes.
  share_import_principal_version = 1
}

# Alphanumeric, so a header, a command or an env file needs no escaping.
ephemeral "random_password" "share_import_principal" {
  length  = 48
  special = false
}

resource "google_secret_manager_secret" "share_import_principal" {
  secret_id = "${var.namespace}-share-import-principal"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "share_import_principal" {
  secret                 = google_secret_manager_secret.share_import_principal.id
  secret_data_wo         = ephemeral.random_password.share_import_principal.result
  secret_data_wo_version = local.share_import_principal_version

  lifecycle {
    # The new version must exist before the old one goes, since this stack pins
    # its version.
    create_before_destroy = true
  }
}
