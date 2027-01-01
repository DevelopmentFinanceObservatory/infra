# The list names staff and this repository is public, so it is added by hand as
# a new version (README.md, "Internal engineering accounts"). A change is a new
# version plus a new revision, with no Terraform change.

resource "google_secret_manager_secret" "website_internal_eng_emails" {
  secret_id = "${local.website_name}-internal-eng-emails"

  replication {
    auto {}
  }
}

# Cloud Run fails to start a revision whose secret env var can't be resolved, so
# the secret must always have a version. The app reads an entry without `@` as a
# domain, and `none` is no public mail domain, so the placeholder marks nobody.
# The literal is not sensitive, so it may appear in state.
resource "google_secret_manager_secret_version" "website_internal_eng_emails_placeholder" {
  secret      = google_secret_manager_secret.website_internal_eng_emails.id
  secret_data = "none"
}
