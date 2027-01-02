terraform {
  required_version = ">= 1.5"

  required_providers {
    google = {
      # Every other prod root is locked to 7.x. The cap keeps this one on the
      # same line until they move together.
      source  = "hashicorp/google"
      version = ">= 5.11.0, < 8.0.0"
    }
    cloudflare = {
      # v5 rewrote every resource schema, so the cap keeps a v6 from arriving
      # through a lock refresh.
      source  = "cloudflare/cloudflare"
      version = "~> 5.27"
    }
  }
}

provider "google" {
  project = var.project_id
}

# The API token comes from the CLOUDFLARE_API_TOKEN environment variable: the
# production environment's secret in CI, the keychain in a local run. It needs
# Logs Write on the zone.
provider "cloudflare" {}
