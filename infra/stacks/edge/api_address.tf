# The Cloudflare side of an API address of its own: DNS, sign-in, and the
# entries cloudflare_rules.tf adds to each ruleset, since a zone holds one
# ruleset per phase. The load balancer is another root's, infra/dfo-v2/edge.
# Nothing here exists while var.api_address is null.
#
# Two hosts reach the API. Callers use `<name>`. The website and the AI
# service use `<name>-services`, which only their own Access tokens open. They
# send many people's calls from a few addresses, so the flood limit, which
# counts per address, leaves that host out.
#
# Access guards both hosts, and no setting removes it. Opening the address to
# the public is a change to this file.
variable "api_address" {
  description = "The API's own address, from the api_address output of the root that holds its load balancer (infra/dfo-v2/edge). name is its first DNS label, ipv4 the load balancer, origin_secret the Secret Manager version of the header value Cloud Armor checks, and certificate_records the CNAMEs Google checks before it issues the certificate. Null creates none of it."
  type = object({
    name          = string
    ipv4          = string
    origin_secret = string
    certificate_records = map(object({
      name = string
      data = string
    }))
  })
  default = null

  validation {
    condition     = var.api_address == null || can(regex("^[a-z][a-z0-9-]*-trial$", var.api_address.name))
    error_message = "Only a trial address, whose name ends -trial, can be set here."
  }

  validation {
    condition     = var.api_address == null || can(regex("^projects/[^/]+/secrets/[^/]+/versions/[1-9][0-9]*$", var.api_address.origin_secret))
    error_message = "Pin origin_secret to a numbered Secret Manager version."
  }
}

variable "api_cache_enabled" {
  description = "Cache public /v2 responses at the API's own address, components excepted. Turn it on once the API's takedown Job purges the zone, and off before that Job loses its token (infra/dfo-v2/edge/README.md)."
  type        = bool
  default     = false

  validation {
    condition     = !var.api_cache_enabled || (var.api_address != null && var.edge_cache_enabled)
    error_message = "api_cache_enabled adds the API's hosts to the ruleset edge_cache_enabled creates, so it needs that setting and api_address."
  }
}

locals {
  api_host          = one([for address in var.api_address[*] : "${address.name}.${var.domain}"])
  api_services_host = one([for address in var.api_address[*] : "${address.name}-services.${var.domain}"])
  api_hosts         = compact([local.api_host, local.api_services_host])

  # The provider takes a secret and its version apart. Given both in one name,
  # it reads the latest version of a secret that does not exist.
  api_origin_secret = one([
    for address in var.api_address[*] :
    regex("^(?P<secret>projects/[^/]+/secrets/[^/]+)/versions/(?P<version>[1-9][0-9]*)$", address.origin_secret)
  ])

  # The headers our services prove themselves and name their callers with.
  # They use the services host, so on the callers' host each one is forged. The
  # API checks them too.
  api_first_party_headers = [
    "x-dfo-caller",
    "x-dfo-caller-principal",
    "x-dfo-end-caller",
    "x-dfo-principal",
    "x-dfo-service-token",
  ]

  api_origin_header = {
    for secret in data.google_secret_manager_secret_version.api_origin[*].secret_data :
    (var.origin_auth_header_name) => { operation = "set", value = secret }
  }

  # Added to cloudflare_ruleset.origin_auth.
  api_origin_auth_rules = var.api_address == null ? [] : [
    {
      ref         = "api_origin_auth"
      description = "Add the API's origin secret, and drop the headers only our own services send."
      expression  = "http.host eq \"${local.api_host}\""
      action      = "rewrite"
      action_parameters = {
        headers = merge({ for name in local.api_first_party_headers : name => { operation = "remove", value = null } }, local.api_origin_header)
      }
    },
    {
      ref         = "api_services_origin_auth"
      description = "Add the API's origin secret for our own services."
      expression  = "http.host eq \"${local.api_services_host}\""
      action      = "rewrite"
      action_parameters = {
        headers = local.api_origin_header
      }
    },
  ]
}

# Every plan reads it, so the identity that plans a pull request needs access
# as well as the one that applies.
data "google_secret_manager_secret_version" "api_origin" {
  count   = var.api_address == null ? 0 : 1
  secret  = local.api_origin_secret.secret
  version = local.api_origin_secret.version
}

resource "cloudflare_dns_record" "api" {
  for_each = toset(local.api_hosts)

  zone_id = var.cloudflare_zone_id
  name    = each.key
  type    = "A"
  content = var.api_address.ipv4
  proxied = true
  ttl     = 1
  comment = "Managed by Terraform: infra/stacks/edge"

  # A host that resolves before its Access application exists would answer
  # anyone.
  depends_on = [
    cloudflare_zero_trust_access_application.api,
    cloudflare_zero_trust_access_application.api_services,
  ]
}

# Unproxied, because Google must resolve each CNAME to its own target.
resource "cloudflare_dns_record" "api_certificate_authorization" {
  for_each = var.api_address == null ? {} : var.api_address.certificate_records

  zone_id = var.cloudflare_zone_id
  name    = each.value.name
  type    = "CNAME"
  content = each.value.data
  proxied = false
  ttl     = 1
  comment = "Managed by Terraform: infra/stacks/edge"
}

# One token for each program that must pass Access without a person. The
# website's and the AI service's open the services host, and the scripts' the
# callers' host. Cloudflare lists the permission to manage them under the
# account, so the zone permissions this stack's tokens hold are not enough
# (infra/dfo-v2/edge/README.md, "Before an apply").
resource "cloudflare_zero_trust_access_service_token" "api" {
  for_each = var.api_address == null ? toset([]) : toset(["ai", "scripts", "website"])

  zone_id  = var.cloudflare_zone_id
  name     = "DFO API ${each.key}"
  duration = "8760h"
}

resource "cloudflare_zero_trust_access_application" "api" {
  count = var.api_address == null ? 0 : 1

  zone_id          = var.cloudflare_zone_id
  name             = "DFO API trial"
  type             = "self_hosted"
  session_duration = "24h"

  # service_auth_401_redirect stays unset. It answers 401 where a person needs
  # the sign-in page.
  destinations = [{ type = "public", uri = local.api_host }]

  policies = [
    {
      name       = "Allow the team"
      decision   = "allow"
      precedence = 1
      include = concat(
        [for domain in var.preview_access_email_domains : { email_domain = { domain = domain } }],
        [for email in var.preview_access_emails : { email = { email = email } }],
      )
    },
    {
      name       = "Allow our scripts"
      decision   = "non_identity"
      precedence = 2
      include    = [{ service_token = { token_id = cloudflare_zero_trust_access_service_token.api["scripts"].id } }]
    },
  ]
}

resource "cloudflare_zero_trust_access_application" "api_services" {
  count = var.api_address == null ? 0 : 1

  zone_id          = var.cloudflare_zone_id
  name             = "DFO API for our services"
  type             = "self_hosted"
  session_duration = "24h"
  # Only programs call this host, so a refused one gets a 401 and no sign-in
  # page.
  service_auth_401_redirect = true

  destinations = [{ type = "public", uri = local.api_services_host }]

  policies = [
    {
      name       = "Allow the website and the AI service"
      decision   = "non_identity"
      precedence = 1
      include = [
        for name in ["ai", "website"] : { service_token = { token_id = cloudflare_zero_trust_access_service_token.api[name].id } }
      ]
    },
  ]
}

output "api_access_tokens" {
  description = "The Access service token of each program that calls the API's address, to copy into its environment's Secret Manager by hand."
  value = {
    for name, token in cloudflare_zero_trust_access_service_token.api :
    name => { client_id = token.client_id, client_secret = token.client_secret }
  }
  sensitive = true
}
