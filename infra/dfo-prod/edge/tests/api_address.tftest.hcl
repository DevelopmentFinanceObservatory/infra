# The zone with the API's own address unset, as production runs, and set.
mock_provider "google" {
  mock_data "google_secret_manager_secret_version" {
    defaults = { secret_data = "api-origin-secret" }
  }
  mock_resource "google_certificate_manager_dns_authorization" {
    defaults = {
      dns_resource_record = [{ name = "_acme-challenge_x.example.org.", type = "CNAME", data = "x.authorize.certificatemanager.goog." }]
    }
  }
}
mock_provider "cloudflare" {}
mock_provider "random" {}

# Terraform cannot import from a mocked provider, nor plan an import of a value
# that waits for an apply.
override_resource {
  target          = google_compute_global_address.edge
  override_during = plan
  values          = { address = "192.0.2.1" }
}
override_resource {
  target          = cloudflare_dns_record.apex
  override_during = plan
}
override_resource {
  target          = cloudflare_dns_record.www
  override_during = plan
}
override_resource {
  target          = cloudflare_dns_record.ses_dkim
  override_during = plan
}
override_resource {
  target          = cloudflare_ruleset.redirects
  override_during = plan
}

# Known at plan time, so the Access policies that name them can be read.
override_resource {
  target          = cloudflare_zero_trust_access_service_token.api["ai"]
  override_during = plan
  values          = { id = "token-ai" }
}
override_resource {
  target          = cloudflare_zero_trust_access_service_token.api["scripts"]
  override_during = plan
  values          = { id = "token-scripts" }
}
override_resource {
  target          = cloudflare_zero_trust_access_service_token.api["website"]
  override_during = plan
  values          = { id = "token-website" }
}

variables {
  # The Logpush job this rule needs is read with a token no test holds.
  edge_cache_logpush_check = false
}

run "nothing_exists_while_unset" {
  command = plan

  assert {
    condition = (
      length(cloudflare_dns_record.api) == 0 && length(cloudflare_zero_trust_access_application.api) == 0 &&
      length(cloudflare_zero_trust_access_application.api_services) == 0 && length(cloudflare_zero_trust_access_service_token.api) == 0 &&
      length(cloudflare_ruleset.origin_auth.rules) == 1 && length(cloudflare_ruleset.cache[0].rules) == 1 &&
      cloudflare_ruleset.rate_limit.rules[0].expression == local.studio_path_match &&
      !strcontains(cloudflare_ruleset.rate_limit.rules[1].expression, "http.host")
    )
    error_message = "With no api_address, the zone keeps the website's rules alone."
  }

  # The deployed expression, written out: any change to it changes production.
  assert {
    condition     = cloudflare_ruleset.cache[0].rules[0].expression == "http.request.method eq \"GET\" and ((http.request.uri.path wildcard \"/api/datasets/spec_*/cv_*/files/*\" and not http.request.uri.path wildcard \"/api/datasets/*/*/files/*/*\") or (http.request.uri.path wildcard \"/api/v1/datasets/spec_*/cv_*/files/*\" and not http.request.uri.path wildcard \"/api/v1/datasets/*/*/files/*/*\") or (http.request.uri.path wildcard \"/api/datasets/spec_*/cv_*\" and not http.request.uri.path wildcard \"/api/datasets/*/*/*\") or (http.request.uri.path wildcard \"/api/v1/datasets/spec_*/cv_*\" and not http.request.uri.path wildcard \"/api/v1/datasets/*/*/*\") or (http.request.uri.path wildcard \"/api/datasets/derived/ops_*/ocv_*/files/*\" and not http.request.uri.path wildcard \"/api/datasets/derived/*/*/files/*/*\") or (http.request.uri.path wildcard \"/api/v1/datasets/derived/ops_*/ocv_*/files/*\" and not http.request.uri.path wildcard \"/api/v1/datasets/derived/*/*/files/*/*\") or http.request.uri.path eq \"/api/datasets/heads\" or http.request.uri.path eq \"/api/v1/datasets/heads\") and (starts_with(http.request.uri.path, \"/api/datasets/\") or starts_with(http.request.uri.path, \"/api/v1/datasets/\")) and not http.request.headers.truncated and not any(lower(http.request.headers.names[*])[*] in {\"authorization\" \"x-api-key\"})"
    error_message = "With no api_address, the website's cache rule keeps the expression production runs."
  }
}

run "a_trial_address" {
  command = plan

  variables {
    api_address = {
      name          = "api-trial"
      ipv4          = "192.0.2.10"
      origin_secret = "projects/example/secrets/origin/versions/1"
      certificate_records = {
        public   = { name = "_acme-challenge_a.api-trial.developmentfinance.org", data = "a.authorize.certificatemanager.goog" }
        services = { name = "_acme-challenge_b.api-trial-services.developmentfinance.org", data = "b.authorize.certificatemanager.goog" }
      }
    }
  }

  assert {
    condition = (
      { for host, record in cloudflare_dns_record.api : host => [record.content, record.proxied] } == {
        "api-trial.developmentfinance.org"          = ["192.0.2.10", true]
        "api-trial-services.developmentfinance.org" = ["192.0.2.10", true]
      } && length(cloudflare_dns_record.api_certificate_authorization) == 2
    )
    error_message = "Both hosts are proxied, and each certificate check has its record."
  }

  # A host with no Access application would be open to anyone.
  assert {
    condition = toset([
      for application in concat(cloudflare_zero_trust_access_application.api, cloudflare_zero_trust_access_application.api_services) :
      application.destinations[0].uri
    ]) == toset(keys(cloudflare_dns_record.api))
    error_message = "Every host sits behind an Access application."
  }

  assert {
    condition = (
      toset([for policy in cloudflare_zero_trust_access_application.api[0].policies : policy.decision]) == toset(["allow", "non_identity"]) &&
      [for policy in cloudflare_zero_trust_access_application.api_services[0].policies : policy.decision] == ["non_identity"] &&
      toset([for rule in cloudflare_zero_trust_access_application.api_services[0].policies[0].include : rule.service_token.token_id]) == toset([
        "token-ai", "token-website",
      ])
    )
    error_message = "The team and its scripts reach the callers' host, and only our two services the other."
  }

  assert {
    condition = (
      cloudflare_ruleset.origin_auth.rules[1].expression == "http.host eq \"api-trial.developmentfinance.org\"" &&
      toset([for name, header in cloudflare_ruleset.origin_auth.rules[1].action_parameters.headers : name if header.operation == "remove"]) == toset(local.api_first_party_headers) &&
      cloudflare_ruleset.origin_auth.rules[1].action_parameters.headers["x-dfo-edge-auth"].value == "api-origin-secret" &&
      cloudflare_ruleset.origin_auth.rules[2].action_parameters.headers["x-dfo-edge-auth"].value == "api-origin-secret" &&
      length(cloudflare_ruleset.origin_auth.rules[2].action_parameters.headers) == 1 &&
      !strcontains(cloudflare_ruleset.origin_auth.rules[0].expression, "api-trial")
    )
    error_message = "Outsiders cannot send the headers our services use, and the API's secret goes to its hosts alone."
  }

  assert {
    condition = (
      strcontains(cloudflare_ruleset.rate_limit.rules[1].expression, "http.host eq \"api-trial.developmentfinance.org\"") &&
      alltrue([for rule in cloudflare_ruleset.rate_limit.rules : endswith(rule.expression, "and http.host ne \"api-trial-services.developmentfinance.org\"")])
    )
    error_message = "The flood limit covers the callers' host and leaves the services' out."
  }

  # Given in one name, the provider would read the latest version instead.
  assert {
    condition = (
      data.google_secret_manager_secret_version.api_origin[0].secret == "projects/example/secrets/origin" &&
      data.google_secret_manager_secret_version.api_origin[0].version == "1"
    )
    error_message = "The origin secret is read at its pinned version."
  }

  assert {
    condition = (
      cloudflare_zero_trust_access_application.api[0].service_auth_401_redirect == null &&
      cloudflare_zero_trust_access_application.api_services[0].service_auth_401_redirect
    )
    error_message = "A person gets the sign-in page, and only the services' host answers 401."
  }

  assert {
    condition     = endswith(cloudflare_ruleset.cache[0].rules[0].expression, " and not (http.host in {\"api-trial.developmentfinance.org\" \"api-trial-services.developmentfinance.org\"})")
    error_message = "The website's cache rule leaves the API's hosts out."
  }

  assert {
    condition     = length(cloudflare_ruleset.cache[0].rules) == 1
    error_message = "Nothing of the API's is cached until api_cache_enabled is on."
  }
}

run "caches_the_api_once_told_to" {
  command = plan

  variables {
    api_address = {
      name          = "api-trial"
      ipv4          = "192.0.2.10"
      origin_secret = "projects/example/secrets/origin/versions/1"
      certificate_records = {
        public   = { name = "_acme-challenge_a.api-trial.developmentfinance.org", data = "a.authorize.certificatemanager.goog" }
        services = { name = "_acme-challenge_b.api-trial-services.developmentfinance.org", data = "b.authorize.certificatemanager.goog" }
      }
    }
    api_cache_enabled = true
  }

  assert {
    condition = length(cloudflare_ruleset.cache[0].rules) == 2 && endswith(
      cloudflare_ruleset.cache[0].rules[1].expression,
      " and http.host in {\"api-trial.developmentfinance.org\" \"api-trial-services.developmentfinance.org\"} and not (http.host in {\"api-trial.developmentfinance.org\" \"api-trial-services.developmentfinance.org\"} and starts_with(http.request.uri.path, \"/v2/components\"))"
    )
    error_message = "The /v2 rule covers the API's hosts alone, and leaves components out."
  }
}

run "the_websites_v2_cache_leaves_the_api_out" {
  command = plan

  variables {
    api_address = {
      name          = "api-trial"
      ipv4          = "192.0.2.10"
      origin_secret = "projects/example/secrets/origin/versions/1"
      certificate_records = {
        public   = { name = "_acme-challenge_a.api-trial.developmentfinance.org", data = "a.authorize.certificatemanager.goog" }
        services = { name = "_acme-challenge_b.api-trial-services.developmentfinance.org", data = "b.authorize.certificatemanager.goog" }
      }
    }
    edge_v2_cache_enabled = true
  }

  assert {
    condition     = endswith(cloudflare_ruleset.cache[0].rules[1].expression, " and not (http.host in {\"api-trial.developmentfinance.org\" \"api-trial-services.developmentfinance.org\"})")
    error_message = "The website's /v2 cache does not reach the API's hosts."
  }
}

run "refuses_an_api_cache_without_an_address" {
  command = plan

  variables {
    api_cache_enabled = true
  }
  expect_failures = [var.api_cache_enabled]
}

run "refuses_a_public_name" {
  command = plan

  variables {
    api_address = {
      name                = "api"
      ipv4                = "192.0.2.10"
      origin_secret       = "projects/example/secrets/origin/versions/1"
      certificate_records = {}
    }
  }
  expect_failures = [var.api_address]
}
