mock_provider "google" {}
mock_provider "cloudflare" {}
mock_provider "random" {}

variables {
  project_id                      = "example-test"
  region                          = "europe-west1"
  namespace                       = "test"
  domain                          = "example.com"
  website_service_name            = "website"
  cloudflare_zone_id              = "00000000000000000000000000000000"
  edge_api_requests_per_minute    = 60
  edge_studio_requests_per_minute = 60
  preview_access_email_domains    = ["example.com"]
  edge_cache_enabled              = true
  edge_cache_logpush_check        = false
  edge_v2_cache_enabled           = true
}

run "component_reads_bypass_shared_cache" {
  command = plan
  plan_options {
    target = [cloudflare_ruleset.cache]
  }
  assert {
    condition = anytrue([
      for rule in cloudflare_ruleset.cache[0].rules :
      rule.ref == "v2_components_bypass" &&
      rule.expression == "starts_with(http.request.uri.path, \"/v2/components\")" &&
      rule.action_parameters.cache == false
    ])
    error_message = "Every component and page must go to the origin until withdrawal purges are verified."
  }
  assert {
    condition = anytrue([
      for rule in cloudflare_ruleset.cache[0].rules :
      rule.ref == "v2_public_reads" && rule.action_parameters.cache &&
      strcontains(rule.expression, "and not (starts_with(http.request.uri.path, \"/v2/components\"))")
    ])
    error_message = "Keep the public read rule for the other v2 routes only."
  }
}
