# Admits a request only when it carries the origin secret and comes from one of
# Cloudflare's addresses. The secret alone would admit anyone who learnt it,
# and the addresses alone any Cloudflare customer who points a zone of theirs
# at the load balancer.
locals {
  # Cloud Armor takes at most ten ranges in one rule.
  cloudflare_range_groups = chunklist(var.cloudflare_ipv4_ranges, 10)
  origin_secret_match = join(" || ", [
    for generation in var.origin_secret_generations :
    "request.headers['${local.origin_header_name}'] == '${random_password.origin[generation].result}'"
  ])
}

resource "google_compute_security_policy" "api" {
  name        = "${var.namespace}-api-edge"
  description = "Admit only requests that came through our Cloudflare zone."
  type        = "CLOUD_ARMOR"

  # An expression that reads an absent header matches nothing, so a missing
  # secret has a rule of its own ahead of the comparison.
  rule {
    action      = "deny(403)"
    priority    = 1000
    description = "No origin secret."

    match {
      expr {
        expression = "!has(request.headers['${local.origin_header_name}'])"
      }
    }
  }

  rule {
    action      = "deny(403)"
    priority    = 1001
    description = "A wrong origin secret."

    match {
      expr {
        expression = "!(${local.origin_secret_match})"
      }
    }
  }

  dynamic "rule" {
    for_each = local.cloudflare_range_groups
    content {
      action      = "allow"
      priority    = 1100 + rule.key
      description = "From Cloudflare, with the origin secret."

      match {
        versioned_expr = "SRC_IPS_V1"

        config {
          src_ip_ranges = rule.value
        }
      }
    }
  }

  rule {
    action      = "deny(403)"
    priority    = 2147483647
    description = "Default: deny everything else."

    match {
      versioned_expr = "SRC_IPS_V1"

      config {
        src_ip_ranges = ["*"]
      }
    }
  }

  depends_on = [google_project_service.apis]
}
