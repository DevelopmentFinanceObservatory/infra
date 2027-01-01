# Slack issues the webhook URL, so the values are added by hand as new versions
# (README.md, "Feedback Slack webhook"). To rotate a leaked webhook, revoke it
# in Slack and add the reissued URL as a new version, with no Terraform change.

resource "google_secret_manager_secret" "website_feedback_slack_webhook" {
  secret_id = "${local.website_name}-feedback-slack-webhook"

  replication {
    auto {}
  }
}

# Cloud Run fails to start a revision whose secret env var can't be resolved, so
# the secret must always have a version. The app treats any value that isn't a
# Slack webhook URL as "notifications off". The literal is not sensitive, so it
# may appear in state.
resource "google_secret_manager_secret_version" "website_feedback_slack_webhook_placeholder" {
  secret      = google_secret_manager_secret.website_feedback_slack_webhook.id
  secret_data = "disabled"
}
