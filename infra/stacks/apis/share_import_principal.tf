# The share import principal is a bearer value the website's share migration Job
# (the `website` stack's share_migrate_job.tf) mounts. The API has no share
# import route and does not mount this secret, so it goes with that Job.
# This stack applies before `website`, which `apply.yml` does by listing it as
# a producer stack. The Job reads the secret by id, and its accessor grant fails
# while the secret does not exist.

locals {
  # Single counter for the write-only pair below. The ephemeral value
  # regenerates every plan but only reaches the secret version when this
  # number changes. Bump it to rotate.
  share_import_principal_version = 1
}

# Alphanumeric only, so the value drops into the `x-dfo-principal` header, a
# curl command, or an env file with no escaping anywhere.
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
    # A counter bump replaces this resource, and the replacement must exist
    # before the old version is destroyed, so `latest` always resolves.
    create_before_destroy = true
  }
}
