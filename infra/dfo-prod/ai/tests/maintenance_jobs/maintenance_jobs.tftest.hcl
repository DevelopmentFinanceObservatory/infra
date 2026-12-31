# Plans the root with mocked providers and this environment's env.auto.tfvars,
# and checks the harness maintenance Jobs (harness_maintenance_jobs.tf): each
# renders, takes its image from var.harness_maintenance_job_image, defaults to
# a non-committing mode, and nothing executes or schedules it.
#   cd infra/dfo-prod/ai && terraform init -backend=false && terraform test -test-directory=tests/maintenance_jobs
mock_provider "google" {
  mock_data "google_secret_manager_secret_version" {
    defaults = { secret_data = "{\"mcp_token_readers\":{},\"studio_token_readers\":{}}" }
  }
}
# The random provider runs as itself: mocks cannot stand in for the
# ephemeral random_password in studio_token.tf and mcp_token.tf.

override_data {
  target = data.google_service_account.ai_deployer
  values = {
    name  = "projects/prod-fin-observatory/serviceAccounts/dfo-ai-deployer@prod-fin-observatory.iam.gserviceaccount.com"
    email = "dfo-ai-deployer@prod-fin-observatory.iam.gserviceaccount.com"
  }
}

# The runtime account's email, known at plan time so the Jobs' account
# compares.
override_resource {
  target          = module.ai_service.google_service_account.runtime
  override_during = plan
  values = {
    name   = "projects/prod-fin-observatory/serviceAccounts/dfo-prod-ai-run@prod-fin-observatory.iam.gserviceaccount.com"
    email  = "dfo-prod-ai-run@prod-fin-observatory.iam.gserviceaccount.com"
    member = "serviceAccount:dfo-prod-ai-run@prod-fin-observatory.iam.gserviceaccount.com"
  }
}

# A mocked provider cannot read the hand-made Job, so these runs create it.
variables {
  adopt_hand_made_plan_rewrite_job = false
}

run "default_image" {
  command = plan

  assert {
    condition     = toset(keys(google_cloud_run_v2_job.harness_maintenance)) == toset(["plan-rewrite", "price-key-rewrite", "conversion-restore", "cited-frames-export"])
    error_message = "Each harness maintenance tool must have its Job."
  }
  assert {
    condition     = alltrue([for tool, job in google_cloud_run_v2_job.harness_maintenance : job.name == "${var.namespace}-ai-${tool}"])
    error_message = "Each Job must be named <namespace>-ai-<tool>."
  }
  assert {
    condition     = alltrue([for job in google_cloud_run_v2_job.harness_maintenance : job.template[0].template[0].containers[0].image == module.ai_service.image])
    error_message = "With no job image set, each Job must be created on the service's image."
  }
  assert {
    condition     = alltrue([for job in google_cloud_run_v2_job.harness_maintenance : job.template[0].template[0].service_account == module.ai_service.runtime_service_account_email])
    error_message = "Each Job must run as the service's runtime account, the only identity the session database admits."
  }
  assert {
    condition = alltrue([for job in google_cloud_run_v2_job.harness_maintenance : toset([
      for env in job.template[0].template[0].containers[0].env : env.name if startswith(env.name, "SESSION_STORE_")
    ]) == toset(["SESSION_STORE_INSTANCE_CONNECTION_NAME", "SESSION_STORE_DATABASE", "SESSION_STORE_RUNTIME_DB_USER"])])
    error_message = "Each Job must carry the service's three SESSION_STORE_* settings."
  }
  assert {
    condition = { for tool, job in google_cloud_run_v2_job.harness_maintenance : tool => [
      for env in job.template[0].template[0].containers[0].env : one(one(env.value_source).secret_key_ref).secret if env.name == "LIVE_REFRESH_PRINCIPAL"
      ] } == {
      "plan-rewrite"        = []
      "price-key-rewrite"   = [var.live_refresh_principal_secret_id]
      "conversion-restore"  = []
      "cited-frames-export" = []
    }
    error_message = "Only the price key rewrite, which imports datasets into dfo-apis, must read the live-refresh principal."
  }
  assert {
    condition     = alltrue([for job in google_cloud_run_v2_job.harness_maintenance : job.template[0].template[0].vpc_access[0].egress == "PRIVATE_RANGES_ONLY"])
    error_message = "Each Job must reach Postgres over the service's PSC network."
  }
}

# dfo-ai's deploy workflow moves every Job named in the list, so each needs
# the deployer's grant and a place in the list.
run "deployer_moves_each_job" {
  command = plan

  assert {
    condition = { for tool, grant in google_cloud_run_v2_job_iam_member.harness_maintenance_deployer_run_developer : tool => [grant.name, grant.location, grant.project, grant.role, grant.member] } == {
      for tool, job in google_cloud_run_v2_job.harness_maintenance : tool => [job.name, var.region, var.project_id, "roles/run.developer", "serviceAccount:dfo-ai-deployer@prod-fin-observatory.iam.gserviceaccount.com"]
    }
    error_message = "The ai deployer must hold roles/run.developer on each Job."
  }
  assert {
    condition     = output.harness_maintenance_job_list == "dfo-prod-ai-cited-frames-export dfo-prod-ai-conversion-restore dfo-prod-ai-plan-rewrite dfo-prod-ai-price-key-rewrite"
    error_message = "The list handed to dfo-ai must name every Job, separated by spaces."
  }
}

run "job_image" {
  command = plan

  variables {
    harness_maintenance_job_image = "example.invalid/dfo-ai:next"
  }

  assert {
    condition     = alltrue([for job in google_cloud_run_v2_job.harness_maintenance : job.template[0].template[0].containers[0].image == "example.invalid/dfo-ai:next"])
    error_message = "Each Job must be created on var.harness_maintenance_job_image when it is set."
  }
  assert {
    condition     = module.ai_service.image == "gcr.io/cloudrun/hello"
    error_message = "The job image must leave the service's image alone."
  }
}

run "non_committing_defaults" {
  command = plan

  assert {
    condition = { for tool, job in google_cloud_run_v2_job.harness_maintenance : tool => slice(job.template[0].template[0].containers[0].args, 0, 2) } == {
      "plan-rewrite"        = tolist(["-m", "harness.db.plan_rewrite"])
      "price-key-rewrite"   = tolist(["-m", "harness.db.price_key_rewrite"])
      "conversion-restore"  = tolist(["-m", "harness.db.conversion_restore"])
      "cited-frames-export" = tolist(["-m", "harness.cited_frames_export"])
    }
    error_message = "Each Job must run its own module under python -m."
  }
  assert {
    condition = alltrue(flatten([for job in google_cloud_run_v2_job.harness_maintenance : [
      for arg in job.template[0].template[0].containers[0].args : !contains(["--apply", "--drop-backup", "--expect"], arg)
    ]]))
    error_message = "No Job may default to a committing mode; the operator passes --apply or --drop-backup per execution."
  }
  assert {
    condition     = google_cloud_run_v2_job.harness_maintenance["plan-rewrite"].template[0].template[0].containers[0].args == tolist(["-m", "harness.db.plan_rewrite", "--count"])
    error_message = "The plan rewrite Job must default to its read-only --count."
  }
  assert {
    condition     = google_cloud_run_v2_job.harness_maintenance["price-key-rewrite"].template[0].template[0].containers[0].args == tolist(["-m", "harness.db.price_key_rewrite", "--help"])
    error_message = "The price key rewrite must default to --help: its dry run still imports into dfo-apis."
  }
  assert {
    condition     = google_cloud_run_v2_job.harness_maintenance["cited-frames-export"].template[0].template[0].containers[0].args == tolist(["-m", "harness.cited_frames_export", "--help"])
    error_message = "The cited frames export must default to --help: its only mode writes an object."
  }
}

# A failed task must not rerun on its own: an exit 3 means "busy, run again"
# and the operator decides, and a retry would repeat an --apply or
# --drop-backup the operator passed once.
run "never_retried" {
  command = plan

  assert {
    condition     = alltrue([for job in google_cloud_run_v2_job.harness_maintenance : job.template[0].template[0].max_retries == 0])
    error_message = "No harness maintenance Job may retry a failed task."
  }
}

# The GA google_cloud_run_v2_job has no execution trigger, so a schedule is
# the one way Terraform could run a Job.
# The stack's one Cloud Scheduler job is the Langfuse export's, so the run
# turns it on and checks that there is something to iterate.
run "never_scheduled" {
  command = plan

  variables {
    langfuse_export_enabled = true
  }

  assert {
    condition     = length(google_cloud_scheduler_job.langfuse_export) == 1 && length(google_cloud_run_v2_job.harness_maintenance) == 4
    error_message = "The check needs the Langfuse export's trigger and all four maintenance Jobs to compare."
  }
  assert {
    condition = alltrue(flatten([for tick in google_cloud_scheduler_job.langfuse_export : [
      for job in google_cloud_run_v2_job.harness_maintenance : !strcontains(tick.http_target[0].uri, "/jobs/${job.name}:")
    ]]))
    error_message = "No Cloud Scheduler job may trigger a harness maintenance Job."
  }
}

# A mocked provider cannot import, so this checks the id the import block
# reads against the hand-made Job's, and that the Job it lands in has its name.
run "adopts_hand_made_plan_rewrite" {
  command = plan

  assert {
    condition     = var.adopt_hand_made_plan_rewrite_job == false && local.hand_made_plan_rewrite_job_id == "projects/prod-fin-observatory/locations/europe-west1/jobs/dfo-prod-ai-plan-rewrite"
    error_message = "The import must read the hand-made dfo-prod-ai-plan-rewrite Job."
  }
  assert {
    condition     = endswith(local.hand_made_plan_rewrite_job_id, "/jobs/${google_cloud_run_v2_job.harness_maintenance["plan-rewrite"].name}")
    error_message = "The imported Job must keep the hand-made Job's name."
  }
}
