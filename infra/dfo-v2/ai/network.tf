# Replaces the stack's network.tf under the same module name. The service and
# the maintenance Jobs send their egress onto the API root's subnet (../apis,
# module.psc_network), whose endpoint and private zone already reach the v2
# Cloud SQL instance. Apply ../apis first, and keep that network while this
# service runs.
module "psc_network" {
  source = "./shared-psc-network"

  project_id   = var.project_id
  region       = var.region
  network_name = "${var.namespace}-apis-psc"
}
