# Exposes the API root's PSC network and subnet under the two outputs of
# modules/consumer-psc-network, which the stack files read. Both reads fail the
# plan when the API root has not built the network or has renamed it.

variable "project_id" {
  description = "Project that holds the API root's network."
  type        = string
}

variable "region" {
  description = "Region of the API root's subnet."
  type        = string
}

variable "network_name" {
  description = "Name of the API root's network. Its subnet is \"<network_name>-subnet\", as modules/consumer-psc-network names it."
  type        = string
}

# The subnet's `network` attribute is a URL, and Cloud Run takes the
# `projects/...` id, so the network has its own read.
data "google_compute_network" "this" {
  project = var.project_id
  name    = var.network_name
}

data "google_compute_subnetwork" "this" {
  project = var.project_id
  region  = var.region
  name    = "${var.network_name}-subnet"
}

output "network_id" {
  description = "Id of the API root's network."
  value       = data.google_compute_network.this.id
}

output "subnetwork_id" {
  description = "Id of the API root's subnet."
  value       = data.google_compute_subnetwork.this.id
}

output "subnetwork_name" {
  description = "Name of the subnet read, for tests."
  value       = data.google_compute_subnetwork.this.name
}

output "subnetwork_region" {
  description = "Region of the subnet read, for tests."
  value       = data.google_compute_subnetwork.this.region
}
