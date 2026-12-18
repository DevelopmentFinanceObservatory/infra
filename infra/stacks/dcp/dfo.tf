# DFO-specific infrastructure — additions on our side, kept separate from
# main.tf so regenerating the upstream Data Commons stack scaffolding never
# clobbers them.

# The Data Commons API key comes from this hand-seeded secret, not from
# dfo.auto.tfvars and not from var.auth_google_datacommons_api_key (which stays
# at its "" default). dfo_override.tf injects it into module.stack's auth_config.
# This is the input secret, distinct from the module-managed dfo-dev-dc-api-key
# the stack creates downstream of it. See dfo.README.md, "The DC key
# redirection", for why the wiring works this way.
data "google_secret_manager_secret_version" "dc_key" {
  secret = "projects/${var.project_id}/secrets/dc-api-key"
}

# Stop plan and apply loudly when the sourced key is empty, rather than letting
# the module blank the live DC key. A precondition hard-fails; a `check` would
# only warn.
#
# The same guard fails plan when region or namespace is left at its upstream
# default. variables.tf is CLI-owned and keeps those defaults ("us-central1"
# and ""), so an environment's dfo.auto.tfvars that omits either would
# otherwise deploy to the wrong region or under unprefixed names.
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

# Declared here, not in variables.tf, which keeps the upstream CLI's variables.
# Each Gemini caller reads its own key through its own secret. Prod's keys sit
# in one AI Studio project, gen-lang-client-0530528735, and dev's in
# dev-fin-observatory, so Monitoring's request counts by credential split
# spend by caller. The billing export splits it only by project.
variable "search_api_gemini_api_key_secret_id" {
  description = "Secret Manager id of the Gemini API key set on the Data Commons service as GEMINI_API_KEY for the DFO prototype app, such as dfo-prod-dcp-gemini-api-key. Created outside Terraform, and it must hold a version, or the revision the script creates cannot start."
  type        = string
}

variable "gemini_api_key_retained_secret_ids" {
  description = "Secret Manager ids of Gemini key secrets a previous Data Commons service revision still mounts as GEMINI_API_KEY. The serving SA keeps secretAccessor on each, so that revision can start instances and take rollback traffic. Empty the list once the rollback window passes."
  type        = list(string)
  default     = []
}

# Fails the plan when the secret does not exist, before the grant and the
# script point at it.
data "google_secret_manager_secret" "search_api_gemini" {
  secret_id = var.search_api_gemini_api_key_secret_id
}

# The serving SA reads the Gemini key secret, and any secret in
# var.gemini_api_key_retained_secret_ids, through these per-secret grants.
# The stack module grants it the DC and Maps key secrets the same way and no
# project-wide secretmanager.secretAccessor. Keyed by secret id, so a secret
# that moves from the mount to the retained list keeps its grant. Each
# environment root's gemini_key_moves.tf moved this grant from its unkeyed
# address to its secret id.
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

# Wire GEMINI_API_KEY onto the datacommons service for the DFO prototype app
# (the Next.js server custom_dc/dfo/start.sh launches behind /prototype). Two of
# its routes read the key:
#
# - /prototype/api/similarity embeds text through the Gemini API. Without the
#   key it falls back to deterministic pseudo-embeddings, so it still answers
#   but its scores are not real.
# - /prototype/api/skill-compare runs a Gemini agent. Without the key both arms
#   return "No Gemini API key configured" and no answer.
#
# /api/search/* does not depend on the key: the prototype app proxies it to
# dfo-apis. The website and mixer do not read it either, since DataGemma only
# loads when ENABLE_DATAGEMMA=true, which this stack does not set.
#
# The key lives in Secret Manager as var.search_api_gemini_api_key_secret_id,
# and the serving SA reads it through the per-secret grant above.
#
# The pinned stack module takes no input for adding secret env vars, so the key
# goes on after the module deploys the service. The script header explains why it
# calls the Cloud Run Admin API instead of gcloud.
#
# The module stamps FORCE_RESTART=timestamp() and publishes a fresh revision
# without GEMINI_API_KEY on every apply, so this has to re-run every apply, hence
# the timestamp() trigger. Between the module's revision and the script's, the
# two routes above run without the key. If the script fails, the apply fails and
# the keyless revision keeps serving. That includes a revision Cloud Run cannot
# start because the serving SA cannot read the secret: the script reports the
# failed rollout and traffic stays on the module's revision. Rerun the script by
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

# dcp-tools reads the ingestion workflow's definition (workflows.workflows.get)
# before it starts an execution, and it does so as the workflow service account
# when the caller impersonates it. The stack module grants that account only
# roles/workflows.invoker, which lacks the permission.
resource "google_project_iam_member" "ingestion_workflow_sa_viewer" {
  count = var.enable_ingestion ? 1 : 0

  project = var.project_id
  role    = "roles/workflows.viewer"
  member  = "serviceAccount:${module.stack.ingestion_workflow_service_account_email}"
}

# Ingestion postprocessing writes its aggregates back to Spanner with BigQuery
# EXPORT DATA, which BigQuery runs only in an Enterprise or Enterprise Plus
# reservation. On-demand jobs fail with "Exporting to Cloud Spanner requires a
# reservation with ENTERPRISE edition or higher".
#
# The stack module's own reservation
# (var.spanner_create_bigquery_reservation) takes every query in the project.
# The origin catalogue job queries every 15 minutes, and each burst bills at
# least 50 slots for 60 seconds, about 80 slot-hours a day. This assignment
# names the postprocessing service account as its principal, so only
# ingestion bills slots and every other query runs on demand.
#
# Autoscaling moves in steps of 50 slots, so max_slots = 50 is the smallest
# reservation that can run a job. Postprocessing averages under 22 slots in its
# busiest minute. With no baseline, an idle reservation bills nothing.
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

# The module does not output the postprocessing service account, so the email is
# built the way its postprocessing_job module names it. A data source read after
# module.stack would be unknown on every plan, since the module always has
# changes, and would replace the assignment on every apply.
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

# DCP 1.1.6 runs preprocessing on Cloud Batch and drops the Cloud Run
# preprocessing job. Prod state holds that job with deletion_protection = true,
# a Terraform-side flag that blocks the destroy, and the module no longer
# declares the job, so no apply can clear the flag first. Terraform forgets the
# job here, and infra/dfo-prod/dcp/dfo.README.md, "Retired preprocessing job",
# gives the gcloud command that deletes it.
removed {
  from = module.stack.module.ingestion_preprocessing_job.google_cloud_run_v2_job.dc_data_job

  lifecycle {
    destroy = false
  }
}
