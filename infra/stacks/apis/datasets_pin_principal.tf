# The value that the pin door (`datasets_api.doors.pin`) compares
# `x-dfo-principal` with. Unset, the door refuses every caller. It is separate
# from the publish value because a pin is permanent (there is no unpin route),
# and the two must rotate independently. Whoever learns it can pin. With
# `var.allow_unauthenticated` false, that also needs an invoker grant ("Caller
# authentication" in the README).

locals {
  # Bump to rotate. The value changes on every plan but reaches the secret only
  # when this number changes.
  datasets_pin_principal_version = 1
}

# Alphanumeric, so a header, a command or an env file needs no escaping.
ephemeral "random_password" "datasets_pin_principal" {
  length  = 48
  special = false
}

resource "google_secret_manager_secret" "datasets_pin_principal" {
  secret_id = "${var.namespace}-datasets-pin-principal"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "datasets_pin_principal" {
  secret                 = google_secret_manager_secret.datasets_pin_principal.id
  secret_data_wo         = ephemeral.random_password.datasets_pin_principal.result
  secret_data_wo_version = local.datasets_pin_principal_version

  lifecycle {
    # The new version must exist before the old one goes, since this stack pins
    # its version.
    create_before_destroy = true
  }
}

resource "google_secret_manager_secret_iam_member" "datasets_pin_principal_readers" {
  for_each  = toset(var.datasets_pin_principal_readers)
  secret_id = google_secret_manager_secret.datasets_pin_principal.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = each.value
}
