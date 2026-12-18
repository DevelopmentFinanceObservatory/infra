# The service shares the API root's private network path to the v2 Cloud SQL
# instance (../apis, module.psc_network). The instance admits this project's
# endpoints, and that network's private zone answers for the instance's PSC
# name, so Direct VPC egress onto its subnet reaches the session store with no
# second endpoint or zone. This root therefore leaves out the stack's
# network.tf. Apply ../apis first, and keep that network while this service
# runs.
#
# Both reads fail the plan when ../apis has not built the network or has
# renamed it. The network has its own read because the subnet's `network`
# attribute is a URL, and the service takes the `projects/...` ids that the
# API root's Jobs pass from module.psc_network.
data "google_compute_network" "apis_psc" {
  project = var.project_id
  name    = "dfo-v2-apis-psc"
}

data "google_compute_subnetwork" "apis_psc" {
  project = var.project_id
  region  = var.region
  name    = "${data.google_compute_network.apis_psc.name}-subnet"
}

locals {
  shared_psc_network = {
    network    = data.google_compute_network.apis_psc.id
    subnetwork = data.google_compute_subnetwork.apis_psc.id
  }
}
