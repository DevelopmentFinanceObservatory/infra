# Private, like every v2 service: only a caller holding roles/run.invoker on
# it reaches it (access.tf). min_instances keeps the stack default of 0.
module "website_service" {
  allow_unauthenticated = false
}

# The v2 block, 10.101.0.0/16, as for ../apis. See
# infra/modules/consumer-psc-network/README.md.
module "psc_network" {
  subnet_cidr = "10.101.1.0/24"
}
