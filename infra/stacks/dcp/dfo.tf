# DFO's additions, kept out of main.tf so that regenerating the upstream stack
# scaffolding never overwrites them.

# The Data Commons API key comes from this hand-seeded secret.
# `auth_google_datacommons_api_key` stays "", and dfo_override.tf passes this
# value to the stack module, which writes a second secret,
# `<namespace>-dc-api-key`. See dfo.README.md, "The DC key redirection".
data "google_secret_manager_secret_version" "dc_key" {
  secret = "projects/${var.project_id}/secrets/dc-api-key"
}

# An empty key would blank the live one. A precondition fails the plan, where a
# `check` would only warn. variables.tf belongs to the upstream CLI and keeps
# its defaults for region and namespace, so an environment that omits either
# would deploy to the wrong region or under unprefixed names.
resource "null_resource" "dc_key_guard" {
  lifecycle {
    precondition {
      condition     = data.google_secret_manager_secret_version.dc_key.secret_data != ""
      error_message = "Data Commons API key is empty. It is sourced from the dc-api-key Secret Manager secret and wired into module.stack.auth_config by dfo_override.tf. Add a non-empty version to that secret (owner: gcloud secrets versions add) before planning dcp."
    }
    precondition {
      condition     = var.region != "us-central1"
      error_message = "region is the upstream default \"us-central1\". Set it in this environment's dfo.auto.tfvars."
    }
    precondition {
      condition     = var.namespace != ""
      error_message = "namespace is empty, the upstream default. Set it in this environment's dfo.auto.tfvars."
    }
  }
}

# Declared here because variables.tf keeps the upstream CLI's variables. Each
# Gemini caller has its own key and secret, so that Monitoring's request counts
# by credential split spend by caller. The billing export splits it only by
# project.
variable "search_api_gemini_api_key_secret_id" {
  description = "Secret Manager id of the Gemini API key set on the Data Commons service as GEMINI_API_KEY for the DFO prototype app, such as dfo-prod-dcp-gemini-api-key. Created outside Terraform, and it must hold a version, or the revision the script creates cannot start."
  type        = string
}

variable "gemini_api_key_retained_secret_ids" {
  description = "Secret Manager ids of Gemini key secrets a previous Data Commons service revision still mounts as GEMINI_API_KEY. The serving SA keeps secretAccessor on each, so that revision can start instances and take rollback traffic. Empty the list once the rollback window passes."
  type        = list(string)
  default     = []
}

# Fails the plan when the secret does not exist.
data "google_secret_manager_secret" "search_api_gemini" {
  secret_id = var.search_api_gemini_api_key_secret_id
}

# The serving SA has no project-wide secretAccessor. Keyed by secret id, so a
# secret that moves from the mount to the retained list keeps its grant. Each
# environment root's gemini_key_moves.tf moved this grant to its keyed address.
resource "google_secret_manager_secret_iam_member" "serving_sa_gemini_key" {
  for_each = setunion(
    [data.google_secret_manager_secret.search_api_gemini.secret_id],
    var.gemini_api_key_retained_secret_ids,
  )

  project   = var.project_id
  secret_id = each.value
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${module.stack.datacommons_service_service_account_email}"
}

# Sets GEMINI_API_KEY on the datacommons service for the DFO prototype app,
# whose /prototype/api/similarity and /prototype/api/skill-compare read it.
# Without it the first answers with scores that are not real and the second with
# an error message. The website, the mixer and /api/search/* do not need it.
#
# The pinned stack module takes no secret env vars, and it publishes a fresh
# revision without the key on every apply, so the script runs after the module
# on every apply, hence timestamp(). If the script fails, or Cloud Run cannot
# start its revision because the serving SA cannot read the secret, the apply
# fails and the module's keyless revision keeps serving. Rerun the script by
# hand with the same arguments to recover.
resource "null_resource" "search_api_gemini_key" {
  triggers = {
    always_run = timestamp()
  }

  provisioner "local-exec" {
    command = <<-EOT
      "${path.root}/../../../scripts/set-search-api-gemini-key.sh" \
        ${var.project_id} \
        ${var.region} \
        ${module.stack.datacommons_service_name} \
        ${data.google_secret_manager_secret.search_api_gemini.secret_id}
    EOT
  }

  depends_on = [
    module.stack,
    google_secret_manager_secret_iam_member.serving_sa_gemini_key,
  ]
}

# dcp-tools reads the workflow's definition before it starts an execution, as
# the workflow service account when the caller impersonates it. The stack module
# grants that account only roles/workflows.invoker, which lacks
# workflows.workflows.get.
resource "google_project_iam_member" "ingestion_workflow_sa_viewer" {
  count = var.enable_ingestion ? 1 : 0

  project = var.project_id
  role    = "roles/workflows.viewer"
  member  = "serviceAccount:${module.stack.ingestion_workflow_service_account_email}"
}

# Postprocessing writes its aggregates to Spanner with BigQuery EXPORT DATA,
# which runs only in an Enterprise or Enterprise Plus reservation.
#
# The stack module's own reservation (`spanner_create_bigquery_reservation`)
# takes every query in the project, and the origin catalogue job's alone would
# bill about 80 slot-hours a day. This assignment names the postprocessing
# account as its principal, so only ingestion bills slots.
#
# Autoscaling moves in steps of 50 slots, so 50 is the smallest `max_slots` that
# can run a job. With no baseline, an idle reservation bills nothing.
resource "google_bigquery_reservation" "ingestion_postprocessing" {
  count = var.enable_ingestion && var.ingestion_workflow_enable_bigquery_postprocessing ? 1 : 0

  project       = var.project_id
  location      = var.region
  name          = "${var.namespace}-ingestion-postprocessing"
  edition       = "ENTERPRISE"
  slot_capacity = 0

  autoscale {
    max_slots = 50
  }

  depends_on = [google_project_service.apis]
}

# The module does not output the postprocessing account, so the email is built
# the way the module names it. A data source read after module.stack would be
# unknown on every plan and would replace the assignment on every apply.
resource "google_bigquery_reservation_assignment" "ingestion_postprocessing" {
  count = length(google_bigquery_reservation.ingestion_postprocessing)

  project     = var.project_id
  location    = var.region
  reservation = google_bigquery_reservation.ingestion_postprocessing[0].id
  assignee    = "projects/${var.project_id}"
  job_type    = "QUERY"
  principal   = "principal://iam.googleapis.com/projects/-/serviceAccounts/${local.global_config.instance_name}-dc-ing-pst-sa@${var.project_id}.iam.gserviceaccount.com"

  depends_on = [module.stack]
}

# DCP 1.1.6 drops the Cloud Run preprocessing job. Prod state has it with
# deletion_protection = true, which blocks the destroy, and no apply can clear a
# flag on a job the module no longer declares. infra/dfo-prod/dcp/dfo.README.md,
# "Retired preprocessing job", gives the gcloud command that deletes the job.
removed {
  from = module.stack.module.ingestion_preprocessing_job.google_cloud_run_v2_job.dc_data_job

  lifecycle {
    destroy = false
  }
}
