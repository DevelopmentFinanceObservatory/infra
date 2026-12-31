# The certificate the load balancer shows Cloudflare, whose SSL mode, Full
# (strict), checks it on every request. It names the two hosts alone. Google
# issues it once infra/dfo-prod/edge has published both CNAMEs.
resource "google_certificate_manager_dns_authorization" "api" {
  for_each = local.hosts

  name   = "${var.namespace}-api-edge-${each.key}"
  domain = each.value
  type   = "PER_PROJECT_RECORD"

  depends_on = [google_project_service.apis]
}

resource "google_certificate_manager_certificate" "api" {
  name = "${var.namespace}-api-edge"

  managed {
    domains            = values(local.hosts)
    dns_authorizations = [for key in keys(local.hosts) : google_certificate_manager_dns_authorization.api[key].id]
  }
}

resource "google_certificate_manager_certificate_map" "api" {
  name = "${var.namespace}-api-edge"

  depends_on = [google_project_service.apis]
}

resource "google_certificate_manager_certificate_map_entry" "primary" {
  name         = "${var.namespace}-api-edge-primary"
  map          = google_certificate_manager_certificate_map.api.name
  matcher      = "PRIMARY"
  certificates = [google_certificate_manager_certificate.api.id]
}
