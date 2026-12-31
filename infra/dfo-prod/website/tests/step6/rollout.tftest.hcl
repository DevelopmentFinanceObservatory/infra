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

run "website_defaults_are_dark" {
  command = plan

  assert {
    condition = (
      toset(keys(local.website_v2_env)) == toset([
        "V2_VERSIONS_ENABLED", "V2_GRAPH_ENABLED", "V2_VISITOR_TOKENS_ENABLED",
        "V2_COMPONENT_ACCOUNTS_ENABLED", "V2_DOWNLOAD_CITATIONS_ENABLED", "V2_COMPONENTS_ENABLED",
        "V2_COMPONENT_SHARE_WRITES_ENABLED", "V2_COMPONENT_SHARE_REDIRECTS_ENABLED",
        "V2_SEARCH_ENABLED", "V2_STUDIO_SEED_ENABLED",
      ]) &&
      alltrue([for setting in values(local.website_v2_env) : setting == "false"]) &&
      local.website_rollout_env.GUEST_ISSUE_DAILY_MAX == "50" &&
      local.website_rollout_env.V1_ROUTE_NOTICES == "{}" &&
      local.website_rollout_env.V1_ROUTE_RETIREMENTS == "[]" &&
      !contains(keys(local.token_signing_secret), "DFO_TOKEN_SIGNING_KEY")
    )
    error_message = "Production must default to no v2 consumers, key mount, notices or retirements."
  }

  assert {
    condition = (
      length(local.public_apis_env) == 0 && length(local.public_apis_secret_env) == 0 &&
      length(google_cloud_run_v2_service_iam_member.api_key_introspection_invoker) == 0 &&
      length([for env in google_cloud_run_v2_job.website_share_migrate.template[0].template[0].containers[0].env : env.name if startswith(env.name, "APIS_")]) == 0
    )
    error_message = "Production takes nothing of the API's own address, in the service or the share migration Job."
  }

  assert {
    condition = tomap({
      for setting in google_cloud_run_v2_job.website_library_share_check.template[0].template[0].containers[0].env :
      setting.name => setting.value if startswith(setting.name, "V2_")
    }) == tomap({ V2_COMPONENTS_ENABLED = "false", V2_VERSIONS_ENABLED = "false" })
    error_message = "The Library check uses the website's share read switches during rollback."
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

run "library_check_uses_website_share_read_settings" {
  command = plan

  variables {
    website_v2 = { components_enabled = true, versions_enabled = true }
  }

  assert {
    condition = tomap({
      for setting in google_cloud_run_v2_job.website_library_share_check.template[0].template[0].containers[0].env :
      setting.name => setting.value if startswith(setting.name, "V2_")
    }) == tomap({ V2_COMPONENTS_ENABLED = "true", V2_VERSIONS_ENABLED = "true" })
    error_message = "The Library check must use the website's protected read switches."
  }

  assert {
    condition = one([
      for setting in google_cloud_run_v2_job.website_library_share_check.template[0].template[0].containers[0].env :
      "${one(one(setting.value_source).secret_key_ref).secret}:${one(one(setting.value_source).secret_key_ref).version}"
      if setting.name == "LIVE_REFRESH_PRINCIPAL"
    ]) == "${var.live_refresh_principal_secret_id}:latest"
    error_message = "The Library check and website must mount the same refresh credential."
  }
}

run "configure_tokens_and_notice_without_retiring" {
  command = plan

  variables {
    website_v2 = {
      versions_enabled           = true
      visitor_tokens_enabled     = true
      component_accounts_enabled = true
    }
    token_signing_key_version = "7"
    guest_issue_daily_max     = 8
    v1_route_notices = {
      components = { deprecated_at = "2026-12-01T00:00:00Z" }
    }
  }

  assert {
    condition = (
      local.website_rollout_env.V2_VERSIONS_ENABLED == "true" &&
      local.website_rollout_env.V2_VISITOR_TOKENS_ENABLED == "true" &&
      local.website_rollout_env.V2_COMPONENT_SHARE_WRITES_ENABLED == "false" &&
      local.website_rollout_env.GUEST_ISSUE_DAILY_MAX == "8" &&
      local.website_rollout_env.V1_ROUTE_NOTICES == "{\"components\":{\"deprecated_at\":\"2026-12-01T00:00:00Z\"}}" &&
      local.website_rollout_env.V1_ROUTE_RETIREMENTS == "[]" &&
      local.token_signing_secret.DFO_TOKEN_SIGNING_KEY.version == "7" &&
      local.token_signing_env.DFO_TOKEN_ISSUER == "https://dfo-prod.tokens.developmentfinance.org"
    )
    error_message = "Configure signer, guest allowance and notices with consumer writes and retirement still off."
  }
}

run "refuse_visitor_tokens_without_signer" {
  command = plan

  variables {
    website_v2 = { visitor_tokens_enabled = true, component_accounts_enabled = true }
  }

  expect_failures = [var.website_v2]
}

run "refuse_visitor_tokens_without_component_accounts" {
  command = plan

  variables {
    website_v2                = { visitor_tokens_enabled = true }
    token_signing_key_version = "7"
  }

  expect_failures = [var.website_v2]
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
