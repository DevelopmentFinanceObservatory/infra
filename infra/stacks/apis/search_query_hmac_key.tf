# dfo-apis digests each query with this key for the `query_hmac` field of the
# `resolve` log line, so repeats can be counted and guessing a query from the
# logs needs the key. Rotating it breaks repeat counts across the rotation.

locals {
  # Bump to rotate. The value changes on every plan but reaches the secret only
  # when this number changes.
  search_query_hmac_key_version = 1
}

# Alphanumeric, so an env file needs no escaping.
ephemeral "random_password" "search_query_hmac_key" {
  length  = 48
  special = false
}

resource "google_secret_manager_secret" "search_query_hmac_key" {
  secret_id = "${var.namespace}-search-query-hmac-key"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "search_query_hmac_key" {
  secret                 = google_secret_manager_secret.search_query_hmac_key.id
  secret_data_wo         = ephemeral.random_password.search_query_hmac_key.result
  secret_data_wo_version = local.search_query_hmac_key_version

  lifecycle {
    # The new version must exist before the old one goes, since this stack pins
    # its version.
    create_before_destroy = true
  }
}
