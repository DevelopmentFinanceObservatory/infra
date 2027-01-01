terraform {
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 5.11.0"
    }
  }
}

locals {
  subnet_name           = "${var.network_name}-subnet"
  endpoint_address_name = "${var.network_name}-endpoint"
  forwarding_rule_name  = "${var.network_name}-fwd"
  dns_zone_name         = "${var.network_name}-sql"
}

# A dedicated VPC per consumer. Nothing but the PSC endpoint's subnet is in it,
# so it needs no firewall rules.
resource "google_compute_network" "this" {
  project                 = var.project_id
  name                    = var.network_name
  auto_create_subnetworks = false
}

# private_ip_google_access has no effect while callers use PRIVATE_RANGES_ONLY
# egress, since Google's API ranges are public. It matters to a consumer that
# routes all traffic through here. The region is the instance's, since a
# forwarding rule can only target a service attachment in the same region.
resource "google_compute_subnetwork" "this" {
  project                  = var.project_id
  name                     = local.subnet_name
  region                   = var.region
  network                  = google_compute_network.this.id
  ip_cidr_range            = var.subnet_cidr
  private_ip_google_access = true
}

# Reserved apart from the forwarding rule, so the address outlives a replaced
# rule.
resource "google_compute_address" "psc_endpoint" {
  project      = var.project_id
  name         = local.endpoint_address_name
  region       = var.region
  subnetwork   = google_compute_subnetwork.this.id
  address_type = "INTERNAL"
}

# An empty load_balancing_scheme marks a PSC consumer endpoint. The instance's
# allowed_consumer_projects must name this project too, or the endpoint cannot
# connect.
resource "google_compute_forwarding_rule" "psc_endpoint" {
  project               = var.project_id
  name                  = local.forwarding_rule_name
  region                = var.region
  network               = google_compute_network.this.id
  ip_address            = google_compute_address.psc_endpoint.id
  load_balancing_scheme = ""
  target                = var.service_attachment_uri
}

# Stands in for Cloud SQL's own PSC DNS automation, which is in Preview and
# unsupported by the Terraform provider
# (hashicorp/terraform-provider-google#27774). Retire this zone and its record
# once that lands. A private zone answers the same on every network it is
# attached to, and each consumer has its own endpoint address, so each needs its
# own zone. The zone is the record name alone, so it answers for nothing but the
# instance.
resource "google_dns_managed_zone" "psc" {
  project     = var.project_id
  name        = local.dns_zone_name
  dns_name    = "${var.dns_name}."
  description = "Resolves the shared Cloud SQL instance's PSC name to this consumer's endpoint."
  visibility  = "private"

  private_visibility_config {
    networks {
      network_url = google_compute_network.this.id
    }
  }
}

resource "google_dns_record_set" "psc" {
  project      = var.project_id
  managed_zone = google_dns_managed_zone.psc.name
  name         = google_dns_managed_zone.psc.dns_name
  type         = "A"
  ttl          = 300
  rrdatas      = [google_compute_address.psc_endpoint.address]
}
