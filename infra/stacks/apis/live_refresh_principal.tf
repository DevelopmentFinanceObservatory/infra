# The value that gates the routes a live Studio share calls when it opens: `POST
# /api/datasets/frames/refresh` and the Presentation render routes on dfo-apis
# (`x-dfo-principal`), and `POST /api/studio/refresh` on dfo-ai (`Authorization:
# Bearer`). It also gates `POST /internal/datasets/imports`, which dfo-ai's
# service and its price key rewrite Job call. Unset, those routes refuse, and
# the website offers no Live Data option.
# It is separate from the publish and pin values and from the ai stack's
# `STUDIO_API_TOKEN` so that each can rotate alone. It can rebuild frames,
# render cards and store imported definitions, and it can publish and pin
# nothing. Whoever learns it reaches those routes. With
# `var.allow_unauthenticated` false, the dfo-apis routes also need an invoker
# grant.
# This stack applies before `ai` and `website`, since a revision that mounts a
# missing secret fails to start.

locals {
  # Bump to rotate. The value changes on every plan but reaches the secret only
  # when this number changes.
  live_refresh_principal_version = 1
}

# Alphanumeric, so a header, a command or an env file needs no escaping.
ephemeral "random_password" "live_refresh_principal" {
  length  = 48
  special = false
}

resource "google_secret_manager_secret" "live_refresh_principal" {
  secret_id = "${var.namespace}-live-refresh-principal"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "live_refresh_principal" {
  secret                 = google_secret_manager_secret.live_refresh_principal.id
  secret_data_wo         = ephemeral.random_password.live_refresh_principal.result
  secret_data_wo_version = local.live_refresh_principal_version

  lifecycle {
    # The new version must exist before the old one goes, since this stack pins
    # its version.
    create_before_destroy = true
  }
}

resource "google_secret_manager_secret_iam_member" "live_refresh_principal_readers" {
  for_each  = toset(var.live_refresh_principal_readers)
  secret_id = google_secret_manager_secret.live_refresh_principal.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = each.value
}
