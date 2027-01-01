# The website and dfo-ai send this value as `x-dfo-caller-principal`, and
# dfo-apis trusts the `x-dfo-caller` beside it only when the value matches.
# Unset on a sender, it sends neither header. A route that spends an allowance
# answers 503 (`CallerUnresolved`) to a value that does not match
# `DFO_CALLER_PRINCIPAL`, or to any value while that is unset. After a rotation,
# website and dfo-ai instances that started before it get that 503 until a new
# revision replaces them.
# It grants trust in a caller name and opens no route, so it rotates apart from
# the other principals. Whoever learns it can name itself as any visitor and
# spend that visitor's allowance. With `var.allow_unauthenticated` false, that
# also needs an invoker grant.
# This stack applies before `ai` and `website`, since a revision that mounts a
# missing secret fails to start.

locals {
  # Bump to rotate. The value changes on every plan but reaches the secret only
  # when this number changes.
  caller_principal_version = 1
}

# Alphanumeric, so a header, a command or an env file needs no escaping.
ephemeral "random_password" "caller_principal" {
  length  = 48
  special = false
}

resource "google_secret_manager_secret" "caller_principal" {
  secret_id = "${var.namespace}-caller-principal"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "caller_principal" {
  secret                 = google_secret_manager_secret.caller_principal.id
  secret_data_wo         = ephemeral.random_password.caller_principal.result
  secret_data_wo_version = local.caller_principal_version

  lifecycle {
    # The new version must exist before the old one goes, since this stack pins
    # its version.
    create_before_destroy = true
  }
}

resource "google_secret_manager_secret_iam_member" "caller_principal_readers" {
  for_each  = toset(var.caller_principal_readers)
  secret_id = google_secret_manager_secret.caller_principal.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = each.value
}
