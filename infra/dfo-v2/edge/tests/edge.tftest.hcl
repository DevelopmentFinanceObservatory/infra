mock_provider "google" {
  mock_resource "google_certificate_manager_dns_authorization" {
    defaults = {
      dns_resource_record = [{ name = "_acme-challenge_x.example.org.", type = "CNAME", data = "x.authorize.certificatemanager.goog." }]
    }
  }
}
mock_provider "random" {}

run "admits_only_our_cloudflare_zone" {
  command = apply

  assert {
    condition = (
      [for rule in google_compute_security_policy.api.rule : rule.action if rule.priority < 1100] == ["deny(403)", "deny(403)"] &&
      one([for rule in google_compute_security_policy.api.rule : rule.action if rule.priority == 2147483647]) == "deny(403)"
    )
    error_message = "A request with no secret, a wrong one, or an address outside Cloudflare must be refused."
  }

  assert {
    condition = (
      toset(flatten([for rule in google_compute_security_policy.api.rule : rule.match[0].config[0].src_ip_ranges if rule.action == "allow"])) == toset(var.cloudflare_ipv4_ranges) &&
      alltrue([for rule in google_compute_security_policy.api.rule : length(rule.match[0].config[0].src_ip_ranges) <= 10 if rule.action == "allow"])
    )
    error_message = "Every allowed range is Cloudflare's, at most ten to a rule."
  }

  assert {
    condition     = !google_compute_backend_service.api.log_config[0].enable
    error_message = "The load balancer's log lines hold query strings, so it writes none."
  }

  assert {
    condition     = google_compute_backend_service.api.security_policy == google_compute_security_policy.api.id
    error_message = "The backend must sit behind the policy."
  }

  assert {
    condition     = toset(google_certificate_manager_certificate.api.managed[0].domains) == toset(["api-trial.developmentfinance.org", "api-trial-services.developmentfinance.org"])
    error_message = "The certificate names the trial hosts alone."
  }

  assert {
    condition     = length(google_secret_manager_secret_iam_member.origin_readers) == 0
    error_message = "Nobody reads the origin secret until a reader is named."
  }
}

run "a_rotation_admits_both_secrets" {
  command = apply
  variables {
    origin_secret_generations = ["1", "2"]
    origin_secret_readers     = ["serviceAccount:edge@example.iam.gserviceaccount.com"]
  }

  assert {
    condition = (
      length(split(" || ", local.origin_secret_match)) == 2 &&
      output.api_address.origin_secret == google_secret_manager_secret_version.origin["2"].name &&
      length(google_secret_manager_secret_iam_member.origin_readers) == 2
    )
    error_message = "Both secrets work during a rotation, and Cloudflare is given the newer."
  }
}

run "refuses_the_production_name" {
  command = plan
  variables {
    api_name = "api"
  }
  expect_failures = [var.api_name]
}
