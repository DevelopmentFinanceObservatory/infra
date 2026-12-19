# Reads the API root's PSC network and subnet (../../apis, module.psc_network)
# and exposes them under the two outputs of modules/consumer-psc-network, so
# the stack files that name module.psc_network (main.tf for the service,
# harness_maintenance_jobs.tf for the Jobs) egress onto that subnet. It
# creates nothing. Both reads fail the plan when the API root has not built
# the network or has renamed it.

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

# The network has its own read because the subnet's `network` attribute is a
# URL, and Cloud Run takes the `projects/...` ids that modules/consumer-psc-network
# outputs.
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
