# A secret, so that a reader's own domain stays out of this public repository.
# The list is added by hand as new versions (README.md, "Graph Explorer
# readers").

resource "google_secret_manager_secret" "website_graph_explorer_email_domains" {
  secret_id = "${local.website_name}-graph-explorer-email-domains"

  replication {
    auto {}
  }
}

# Cloud Run fails to start a revision whose secret env var can't be resolved, so
# the secret must always have a version. The placeholder has the team's domains,
# which are public.
resource "google_secret_manager_secret_version" "website_graph_explorer_email_domains_placeholder" {
  secret      = google_secret_manager_secret.website_graph_explorer_email_domains.id
  secret_data = join(",", var.graph_explorer_placeholder_email_domains)

  # Changing the variable later must not add a version, which would become
  # `latest` and replace the full list added out-of-band.
  lifecycle {
    ignore_changes = [secret_data]
  }
}
