mock_provider "google" {
  mock_data "google_project" {
    defaults = { number = "533754688761" }
  }
}

mock_provider "time" {}

override_data {
  target = data.google_service_account.website_deployer
  values = {
    name  = "projects/prod-fin-observatory/serviceAccounts/dfo-website-deployer@prod-fin-observatory.iam.gserviceaccount.com"
    email = "dfo-website-deployer@prod-fin-observatory.iam.gserviceaccount.com"
  }
}

# Known at plan time, so the grant's member can be checked.
override_resource {
  target          = module.website_service.google_service_account.runtime
  override_during = plan
  values = {
    email  = "dfo-prod-website-run@prod-fin-observatory.iam.gserviceaccount.com"
    member = "serviceAccount:dfo-prod-website-run@prod-fin-observatory.iam.gserviceaccount.com"
    name   = "projects/prod-fin-observatory/serviceAccounts/dfo-prod-website-run@prod-fin-observatory.iam.gserviceaccount.com"
  }
}

# Stands in for the value the operator supplies.
variables {
  token_signing_key_version = "7"
}

run "website_defaults" {
  command = plan

  assert {
    condition = (
      local.website_rollout_env.GUEST_ISSUE_DAILY_MAX == "50" &&
      local.website_rollout_env.V1_ROUTE_NOTICES == "{}"
    )
    error_message = "Production must default to 50 guests per address and no notices."
  }

  assert {
    condition = length([
      for setting in google_cloud_run_v2_job.website_library_share_check.template[0].template[0].containers[0].env :
      setting.name if length(setting.value_source) > 0
    ]) == 0
    error_message = "The Library check calls the API as the website account and mounts no secret."
  }

  assert {
    condition = (
      google_storage_bucket_iam_member.website_reference_parts_creator.bucket == "prod-fin-observatory-datasets-working" &&
      google_storage_bucket_iam_member.website_reference_parts_creator.role == "roles/storage.objectCreator" &&
      google_storage_bucket_iam_member.website_reference_parts_creator.member == "serviceAccount:dfo-prod-website-run@prod-fin-observatory.iam.gserviceaccount.com" &&
      google_storage_bucket_iam_member.website_reference_parts_creator.condition[0].expression == "resource.name.startsWith(\"projects/_/buckets/prod-fin-observatory-datasets-working/objects/website-identity-references/\")"
    )
    error_message = "The website must only create objects, and only under its own prefix of the working bucket."
  }
}

run "configure_tokens_and_notice" {
  command = plan

  variables {
    guest_issue_daily_max = 8
    v1_route_notices = {
      components = { deprecated_at = "2026-12-01T00:00:00Z" }
    }
  }

  assert {
    condition = (
      local.website_rollout_env.GUEST_ISSUE_DAILY_MAX == "8" &&
      local.website_rollout_env.V1_ROUTE_NOTICES == "{\"components\":{\"deprecated_at\":\"2026-12-01T00:00:00Z\"}}" &&
      local.token_signing_secret.DFO_TOKEN_SIGNING_KEY.version == "7" &&
      local.token_signing_env.DFO_TOKEN_ISSUER == "https://dfo-prod.tokens.developmentfinance.org"
    )
    error_message = "The signer, guest allowance and notices must reach the website."
  }
}

run "refuse_missing_signing_key_version" {
  command = plan

  variables {
    token_signing_key_version = null
  }

  expect_failures = [var.token_signing_key_version]
}

run "refuse_notice_with_sunset_before_deprecation" {
  command = plan

  variables {
    v1_route_notices = {
      graph = { deprecated_at = "2026-12-15T00:00:00Z", sunset_at = "2026-12-01T00:00:00Z" }
    }
  }

  expect_failures = [var.v1_route_notices]
}
