# The service shares the API root's private network path to the v2 Cloud SQL
# instance (../apis, module.psc_network). The instance admits this project's
# endpoints, and that network's private zone answers for the instance's PSC
# name, so Direct VPC egress onto its subnet reaches the session store with no
# second endpoint or zone. This root therefore leaves out the stack's
# network.tf. Apply ../apis first, and keep that network while this service
# runs.
locals {
  shared_psc_network = {
    network    = "projects/v2-fin-observatory/global/networks/dfo-v2-apis-psc"
    subnetwork = "projects/v2-fin-observatory/regions/northamerica-northeast1/subnetworks/dfo-v2-apis-psc-subnet"
  }
}
