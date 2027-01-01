# The app turns email sign-in on only when every setting in this file has a
# value. Cloudflare issues the Turnstile secret key, so its value is added by
# hand as a new version (README.md, "Email sign-in").

resource "google_secret_manager_secret" "website_turnstile_secret_key" {
  secret_id = "${local.website_name}-turnstile-secret-key"

  replication {
    auto {}
  }
}

# Cloud Run fails to start a revision whose secret env var can't be resolved,
# and the mount tracks `latest`, so the secret must always have a version. The
# app reads a blank value as unset, so a single space keeps email sign-in off
# until the real key becomes `latest`. The literal is not sensitive, so it may
# appear in state.
resource "google_secret_manager_secret_version" "website_turnstile_secret_key_placeholder" {
  secret      = google_secret_manager_secret.website_turnstile_secret_key.id
  secret_data = " "
}

locals {
  email_sign_in_env_vars = merge(
    {
      # The SES role's policy allows sending only as this address, compared
      # case-sensitively.
      AUTH_EMAIL_FROM = "DFO Studio <studio@developmentfinance.org>"
    },
    var.ses == null ? {} : {
      SES_ROLE_ARN       = var.ses.role_arn
      SES_REGION         = var.ses.region
      SES_TOKEN_AUDIENCE = var.ses.token_audience
    },
    var.turnstile_site_key == null ? {} : { TURNSTILE_SITE_KEY = var.turnstile_site_key },
  )

  email_sign_in_secret_env_vars = {
    TURNSTILE_SECRET_KEY = { secret_id = google_secret_manager_secret.website_turnstile_secret_key.secret_id }
  }
}
