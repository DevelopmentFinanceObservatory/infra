# The service and the harness maintenance Jobs share the API root's private
# network path to the v2 Cloud SQL instance (../apis, module.psc_network). The
# instance admits this project's endpoints, and that network's private zone
# answers for the instance's PSC name, so Direct VPC egress onto its subnet
# reaches the session store with no second endpoint or zone. This root
# therefore leaves out the stack's network.tf and puts this read-only module
# under the same name, which the stack's main.tf and
# harness_maintenance_jobs.tf read. Apply ../apis first, and keep that network
# while this service runs.
module "psc_network" {
  source = "./shared-psc-network"

  project_id   = var.project_id
  region       = var.region
  network_name = "${var.namespace}-apis-psc"
}
