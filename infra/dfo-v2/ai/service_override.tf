# No warm instance, so the service bills only while a request is in flight.
# Public invocation stays as the stack sets it (allow_unauthenticated = true),
# as in dev and production: the harness's bearer tokens guard the service, and
# the v2 website's Studio and /mcp proxies send those tokens with no Google ID
# token. See README.md, "Public endpoint". The stack's vpc_access reads
# module.psc_network, which network.tf points at the API root's subnet.
module "ai_service" {
  min_instances = 0
}
