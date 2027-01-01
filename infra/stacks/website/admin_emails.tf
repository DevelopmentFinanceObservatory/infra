# The list is private and this repository is public, so it is added by hand as a
# new version (README.md, "Admin emails"). The mount is pinned to
# var.admin_emails_version, so a new version reaches instances only through a
# reviewed pull request. The pin reveals no address, so the reviewer reads the
# version it names. `gcloud run services update` can point the mount elsewhere
# until the next apply.

resource "google_secret_manager_secret" "website_admin_emails" {
  secret_id = "${local.website_name}-admin-emails"

  replication {
    auto {}
  }
}

# Cloud Run fails to start a revision whose secret env var can't be resolved, so
# the first apply needs a version to pin. `none` is not an email address, so it
# admits nobody and /admin/api-keys answers 404. The literal is not sensitive,
# so it may appear in state.
resource "google_secret_manager_secret_version" "website_admin_emails_placeholder" {
  secret      = google_secret_manager_secret.website_admin_emails.id
  secret_data = "none"

  # A replacement would destroy version 1, which a pin of "1" still names, so no
  # new revision could start. prevent_destroy covers Terraform's plans only, so
  # never destroy or disable the version by hand either.
  lifecycle {
    prevent_destroy = true
  }
}
