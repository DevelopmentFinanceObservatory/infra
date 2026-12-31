# The v2 API's load balancer, for a trial address only the team can open. It
# holds no Cloudflare resource: a zone has one ruleset per phase, and
# infra/dfo-prod/edge owns them all, so the DNS records, the Access rules and
# the origin header live there (infra/stacks/edge/api_address.tf), off until
# its api_address variable is set.
terraform {
  required_version = ">= 1.11"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 7.0.0, < 8.0.0"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.7.0"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

resource "google_project_service" "apis" {
  for_each = toset([
    "certificatemanager.googleapis.com",
    "compute.googleapis.com",
    "secretmanager.googleapis.com",
  ])
  service            = each.key
  disable_on_destroy = false
}

locals {
  # The address callers use, and the one our own services use. The second never
  # opens to anyone else and has no per-IP flood limit at the edge, since the
  # website's calls all come from a few addresses.
  hosts = {
    public   = "${var.api_name}.${var.domain}"
    services = "${var.api_name}-services.${var.domain}"
  }
}
