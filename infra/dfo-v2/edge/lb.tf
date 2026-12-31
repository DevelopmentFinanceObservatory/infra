# Global external Application Load Balancer in front of the v2 API's Cloud Run
# service, on 443 only. It has an IPv4 address alone, so armor.tf needs only
# Cloudflare's IPv4 ranges.
resource "google_compute_global_address" "api" {
  name       = "${var.namespace}-api-edge"
  ip_version = "IPV4"

  depends_on = [google_project_service.apis]
}

resource "google_compute_region_network_endpoint_group" "api" {
  name                  = "${var.namespace}-api-edge"
  region                = var.region
  network_endpoint_type = "SERVERLESS"

  cloud_run {
    service = var.apis_service_name
  }

  depends_on = [google_project_service.apis]
}

resource "google_compute_backend_service" "api" {
  name                  = "${var.namespace}-api-edge"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  protocol              = "HTTPS"
  security_policy       = google_compute_security_policy.api.id

  backend {
    group = google_compute_region_network_endpoint_group.api.id
  }

  # A load balancer log line holds the whole URL, query string included, and
  # nothing can leave the query out. The API writes its own line for each
  # request, without it.
  log_config {
    enable = false
  }
}

resource "google_compute_url_map" "api" {
  name            = "${var.namespace}-api-edge"
  default_service = google_compute_backend_service.api.id
}

resource "google_compute_target_https_proxy" "api" {
  name            = "${var.namespace}-api-edge"
  url_map         = google_compute_url_map.api.id
  certificate_map = "//certificatemanager.googleapis.com/${google_certificate_manager_certificate_map.api.id}"
}

resource "google_compute_global_forwarding_rule" "https" {
  name                  = "${var.namespace}-api-edge-https"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  ip_protocol           = "TCP"
  port_range            = "443"
  ip_address            = google_compute_global_address.api.id
  target                = google_compute_target_https_proxy.api.id
}
