# Private: only a caller with roles/run.invoker on it reaches it (access.tf).
module "website_service" {
  allow_unauthenticated = false
}

# The v2 block, 10.101.0.0/16. See infra/modules/consumer-psc-network/README.md.
module "psc_network" {
  subnet_cidr = "10.101.1.0/24"
}
