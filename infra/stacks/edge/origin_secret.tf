# Ordinary managed state, because the Cloud Armor rule and the Cloudflare
# Transform Rule need the same value. Anyone with compute.securityPolicies.get
# on the project can also read it from the Cloud Armor rule's expression.

locals {
  # Bump to rotate the secret. See README.md for what a rotation does.
  origin_auth_rotation = 1

  origin_auth_header_value = random_password.origin_auth.result
}

# Alphanumeric only, so the value needs no escaping in either rule.
resource "random_password" "origin_auth" {
  length  = 48
  special = false

  keepers = {
    rotation = local.origin_auth_rotation
  }
}
