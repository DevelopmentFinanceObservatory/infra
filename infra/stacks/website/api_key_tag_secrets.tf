# A comma-separated list, the first entry signing new keys and every entry
# verifying. A production revision refuses to start without a valid list, so the
# first apply generates version 1 here.
#
# A rotation adds versions by hand, first `old,new` and then `new,old`, and
# moves var.api_key_tag_secrets_version to each in turn, so the old secret keeps
# verifying throughout. Dropping a secret voids every key it signed (README.md,
# "API key tag secrets").

locals {
  # Do not bump this to rotate: the new value has no overlap with the old one
  # and voids every API key in use. prevent_destroy below refuses the
  # replacement.
  website_api_key_tag_secrets_version = 1
}

# Alphanumeric only: a generated comma would split the comma-separated value.
ephemeral "random_password" "website_api_key_tag_secret" {
  length  = 48
  special = false
}

resource "google_secret_manager_secret" "website_api_key_tag_secrets" {
  secret_id = "${local.website_name}-api-key-tag-secrets"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "website_api_key_tag_secrets" {
  secret                 = google_secret_manager_secret.website_api_key_tag_secrets.id
  secret_data_wo         = ephemeral.random_password.website_api_key_tag_secret.result
  secret_data_wo_version = local.website_api_key_tag_secrets_version

  # Destroying or replacing this version voids every key issued before the first
  # rotation. scripts/check-destroys.sh guards secrets, not versions, since
  # other stacks rotate by replacing pinned versions.
  lifecycle {
    prevent_destroy = true
  }
}
