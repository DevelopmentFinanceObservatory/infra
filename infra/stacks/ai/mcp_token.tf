# The bearer secret of the harness's MCP mounts (/mcp/data, /mcp/analysis,
# /mcp/presentation). Unset, the process mints a random token for its in-process
# clients, and no outside caller can reach the mounts.

locals {
  # Bump to rotate. The value changes on every plan but reaches the secret only
  # when this number changes.
  mcp_api_token_version = 1
}

# Alphanumeric, so a header, a command or an env file needs no escaping.
ephemeral "random_password" "mcp_api_token" {
  length  = 48
  special = false
}

resource "google_secret_manager_secret" "mcp_api_token" {
  secret_id = "${var.namespace}-mcp-api-token"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "mcp_api_token" {
  secret                 = google_secret_manager_secret.mcp_api_token.id
  secret_data_wo         = ephemeral.random_password.mcp_api_token.result
  secret_data_wo_version = local.mcp_api_token_version

  lifecycle {
    # The new version must exist before the old one goes, since the service pins
    # its version.
    create_before_destroy = true
  }
}

# People who call the mounts directly, and whoever configures the e2e test
# daemon outside this repository.
resource "google_secret_manager_secret_iam_member" "mcp_api_token_readers" {
  for_each  = toset(nonsensitive(keys(local.principals.mcp_token_readers)))
  secret_id = google_secret_manager_secret.mcp_api_token.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = local.principals.mcp_token_readers[each.key]
}
