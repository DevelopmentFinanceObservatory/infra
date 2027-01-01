# The Cloud SQL instance binds to no VPC and publishes a Private Service Connect
# attachment, so each consumer has its own path.
# infra/modules/consumer-psc-network/README.md has the subnet ranges and the
# reason for no NAT and no firewall.

# A copied value, so that this stack's plan does not depend on an applied
# platform stack.
variable "platform_psc_service_attachment_uri" {
  description = "Target URI of the shared Cloud SQL instance's PSC service attachment, copied from the platform stack's psc_service_attachment_uri output."
  type        = string
}

variable "platform_dns_name" {
  description = "The shared Cloud SQL instance's PSC DNS name, copied from the platform stack's dns_name output."
  type        = string
}

# The dcp and website stacks enable compute.googleapis.com, which the network
# also needs.
resource "google_project_service" "dns" {
  project            = var.project_id
  service            = "dns.googleapis.com"
  disable_on_destroy = false
}

# infra/dfo-v2/ai sends its egress onto this subnet, which it reads by name. An
# endpoint added to this network is reachable from every service on the subnet.
module "psc_network" {
  source = "../../modules/consumer-psc-network"

  project_id = var.project_id
  region     = var.region

  network_name = "${var.namespace}-apis-psc"
  subnet_cidr  = "10.100.3.0/24"

  service_attachment_uri = var.platform_psc_service_attachment_uri
  dns_name               = var.platform_dns_name

  depends_on = [google_project_service.dns]
}
