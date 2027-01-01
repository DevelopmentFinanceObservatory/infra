# Each provider's OAuth client is registered by hand and its two halves stored
# in <website name>-<provider>-client-id and -client-secret (README, "Sign-in
# providers"). The mounts track latest, so a reissued client reaches the next
# revision with no infra change.
#
# Data sources, because a listed provider whose secrets don't exist then fails
# the plan, so a PR cannot merge into a state where the service can't start new
# revisions.

locals {
  sign_in_secret_env_vars = merge([
    for p in var.sign_in_providers : {
      "${upper(p)}_CLIENT_ID"     = { secret_id = data.google_secret_manager_secret.sign_in["${p}-client-id"].secret_id }
      "${upper(p)}_CLIENT_SECRET" = { secret_id = data.google_secret_manager_secret.sign_in["${p}-client-secret"].secret_id }
    }
  ]...)
}

data "google_secret_manager_secret" "sign_in" {
  for_each  = toset(flatten([for p in var.sign_in_providers : ["${p}-client-id", "${p}-client-secret"]]))
  secret_id = "${local.website_name}-${each.key}"
}
