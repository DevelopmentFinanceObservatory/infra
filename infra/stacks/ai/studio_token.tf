# The bearer secret of the harness's studio routes. Without it the harness
# accepts any non-empty bearer token on a public URL and logs STUDIO AUTH IS
# OPEN at startup. It is interim (#12): it goes once callers send service ID
# tokens and the harness is off public access.

locals {
  # Bump to rotate. The value changes on every plan but reaches the secret only
  # when this number changes.
  studio_api_token_version = 1
}

# Alphanumeric, so a header, a command or an env file needs no escaping.
ephemeral "random_password" "studio_api_token" {
  length  = 48
  special = false
}

resource "google_secret_manager_secret" "studio_api_token" {
  secret_id = "${var.namespace}-studio-api-token"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "studio_api_token" {
  secret                 = google_secret_manager_secret.studio_api_token.id
  secret_data_wo         = ephemeral.random_password.studio_api_token.result
  secret_data_wo_version = local.studio_api_token_version

  lifecycle {
    # The new version must exist before the old one goes, since the service pins
    # its version.
    create_before_destroy = true
  }
}

# People who send studio requests from their own machines.
resource "google_secret_manager_secret_iam_member" "studio_api_token_reader" {
  for_each  = toset(nonsensitive(keys(local.principals.studio_token_readers)))
  secret_id = google_secret_manager_secret.studio_api_token.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = local.principals.studio_token_readers[each.key]
}

# The resource above was once keyed by member string. Forgetting the old state
# entries keeps the live bindings.
removed {
  from = google_secret_manager_secret_iam_member.studio_api_token_readers
  lifecycle {
    destroy = false
  }
}
