# The email domains the Graph Explorer admits (dfo-website
# src/lib/auth/reader.ts), mounted as GRAPH_EXPLORER_EMAIL_DOMAINS. The list
# sits in a secret so that a reader's own domain stays out of this public
# repository. Terraform owns the secret container and the mount; the list is
# added out-of-band as new versions (see README.md, "Graph Explorer readers").

resource "google_secret_manager_secret" "website_graph_explorer_email_domains" {
  secret_id = "${local.website_name}-graph-explorer-email-domains"

  replication {
    auto {}
  }
}

# Cloud Run fails to start a revision whose secret env var can't be resolved,
# and the mount tracks `latest`, so the secret must never be versionless. The
# placeholder holds the team's own domains, which are public, so the service
# keeps admitting them between this stack applying and the full list being
# added. Real versions added out-of-band immediately become `latest` and win.
resource "google_secret_manager_secret_version" "website_graph_explorer_email_domains_placeholder" {
  secret      = google_secret_manager_secret.website_graph_explorer_email_domains.id
  secret_data = join(",", var.graph_explorer_placeholder_email_domains)

  # Changing the variable later must not add a version, which would become
  # `latest` and replace the full list added out-of-band.
  lifecycle {
    ignore_changes = [secret_data]
  }
}
