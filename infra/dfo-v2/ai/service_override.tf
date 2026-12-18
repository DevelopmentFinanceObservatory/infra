# Private, like every v2 service: only a caller holding roles/run.invoker on
# it reaches it (access.tf). No warm instance, so the service bills only while
# a request is in flight.
module "ai_service" {
  min_instances         = 0
  allow_unauthenticated = false
  vpc_access            = local.shared_psc_network
}
