# The harness's one-off maintenance tools as Cloud Run Jobs, one Job per
# module, each named "<namespace>-ai-<tool>". dfo-ai's deploy/README.md gives
# each tool's modes, output and exit codes.
#
#   plan-rewrite         python -m harness.db.plan_rewrite --count
#   price-key-rewrite    python -m harness.db.price_key_rewrite --help
#   conversion-restore   python -m harness.db.conversion_restore
#   cited-frames-export  python -m harness.cited_frames_export --help
#
# A Job executed with no overrides writes nothing anywhere: each default is
# its tool's read-only or rolled-back mode, or --help for the price key
# rewrite, whose dry run still imports into dfo-apis, and for the cited-frames
# export, whose only mode writes an object. An operator passes the
# mode to run as an execution's arguments, which replace the default
# arguments whole, so they restate the module:
#
#   gcloud run jobs execute JOB --region=REGION --project=PROJECT --wait \
#     --args=-m,harness.db.price_key_rewrite,--apply
#   gcloud run jobs execute JOB --region=REGION --project=PROJECT --wait \
#     --args=-m,harness.cited_frames_export,--bucket,PROJECT-ai-materialisation-store
#
# Terraform creates the Jobs and never executes them: the GA
# google_cloud_run_v2_job has no execution trigger, and no Cloud Scheduler job
# targets them.
#
# Every Job runs as the service's runtime account, over the service's PSC
# network, with the service's three SESSION_STORE_* settings. The Postgres
# database accepts only that account's IAM login (session_store.tf), so no
# other identity can run these tools without a new database user and grants.

variable "harness_maintenance_job_image" {
  description = "Image the harness maintenance Jobs are created on. Null creates them on the image the ai service reports running. Read at creation only: the image is in lifecycle.ignore_changes, so an operator moves a Job to another image, such as a new release's beside the old service, with `gcloud run jobs update JOB --image=IMAGE`."
  type        = string
  default     = null
}

variable "adopt_hand_made_plan_rewrite_job" {
  description = "Imports an existing \"<namespace>-ai-plan-rewrite\" Job, made by hand with `gcloud run jobs deploy`, into google_cloud_run_v2_job.harness_maintenance[\"plan-rewrite\"] instead of creating it. True where that Job exists; after the import applies, the import block is a no-op."
  type        = bool
  default     = false
}

locals {
  harness_maintenance_job_image = coalesce(var.harness_maintenance_job_image, module.ai_service.image)

  # args is each Job's default argument list, the tool's non-committing mode.
  # dfo_apis marks the tool that calls dfo-apis at DFO_APIS_URL and presents
  # LIVE_REFRESH_PRINCIPAL, which dfo-apis asks of every import.
  harness_maintenance_jobs = {
    # --count reads every conversation read-only and locks no row. The
    # module's own no-argument mode is a dry run that writes and rolls back.
    "plan-rewrite" = {
      args     = ["-m", "harness.db.plan_rewrite", "--count"]
      dfo_apis = false
    }
    # --help prints usage and exits 0. The tool has no read-only mode: its dry
    # run rolls back ai's own rows, but the conversion inside it asks dfo-apis
    # to import and describe each version 1 dataset, and those imports stay.
    # So the dry run, like --apply, is an execution an operator passes on
    # purpose. Either needs DFO_APIS_URL, LIVE_REFRESH_PRINCIPAL and the runtime
    # account's run.invoker on the apis service (main.tf, ai_apis_invoker).
    "price-key-rewrite" = {
      args     = ["-m", "harness.db.price_key_rewrite", "--help"]
      dfo_apis = true
    }
    # A dry run: every restore, then a rollback.
    "conversion-restore" = {
      args     = ["-m", "harness.db.conversion_restore"]
      dfo_apis = false
    }
    # With --bucket, reads in one read-only transaction and writes one new
    # object, create-only, under exports/conversation-frames/v1/ in that
    # bucket; the default --help prints usage and writes nothing.
    # dfo-apis' `admin cited-frames-gate --ai-bucket` and
    # `admin backfill-cited-frames` read it from the same bucket. The runtime
    # account's roles/storage.objectCreator on the bucket
    # (materialisation_store.tf) covers the write.
    "cited-frames-export" = {
      args     = ["-m", "harness.cited_frames_export", "--help"]
      dfo_apis = false
    }
  }
}

locals {
  # The hand-made Job's id, as dfo-ai's deploy/README.md names it
  # ("$SERVICE_AI-plan-rewrite").
  hand_made_plan_rewrite_job_id = "projects/${var.project_id}/locations/${var.region}/jobs/${var.namespace}-ai-plan-rewrite"
}

import {
  for_each = var.adopt_hand_made_plan_rewrite_job ? toset(["plan-rewrite"]) : toset([])

  to = google_cloud_run_v2_job.harness_maintenance[each.key]
  id = local.hand_made_plan_rewrite_job_id
}

resource "google_cloud_run_v2_job" "harness_maintenance" {
  for_each = local.harness_maintenance_jobs

  name     = "${var.namespace}-ai-${each.key}"
  location = var.region
  project  = var.project_id

  deletion_protection = var.stateless_deletion_protection

  template {
    template {
      service_account = module.ai_service.runtime_service_account_email

      # Each tool sweeps conversations one transaction at a time and reports
      # what it left by exit status; 3 means busy, run again, as
      # `plan_rewrite --drop-backup` exits when its table lock is not granted.
      # An automatic retry would repeat an --apply or --drop-backup the
      # operator passed once, before anyone reads its summary.
      max_retries = 0
      timeout     = "1800s"

      containers {
        image   = local.harness_maintenance_job_image
        command = ["python"]
        args    = each.value.args

        resources {
          limits = {
            cpu    = "1"
            memory = "1Gi"
          }
        }

        env {
          name  = "SESSION_STORE_INSTANCE_CONNECTION_NAME"
          value = var.platform_postgres_connection_name
        }

        env {
          name  = "SESSION_STORE_DATABASE"
          value = google_sql_database.ai_sessions.name
        }

        env {
          name  = "SESSION_STORE_RUNTIME_DB_USER"
          value = google_sql_user.ai_sessions_runtime.name
        }

        dynamic "env" {
          for_each = each.value.dfo_apis ? [var.dfo_apis_url] : []
          content {
            name  = "DFO_APIS_URL"
            value = env.value
          }
        }

        # The runtime account reads the secret through the service's own mount
        # of it (main.tf).
        dynamic "env" {
          for_each = each.value.dfo_apis ? [var.live_refresh_principal_secret_id] : []
          content {
            name = "LIVE_REFRESH_PRINCIPAL"
            value_source {
              secret_key_ref {
                secret  = env.value
                version = "latest"
              }
            }
          }
        }
      }

      # The database is reachable only through the PSC endpoint on this
      # network (network.tf). Private ranges only, so the calls to dfo-apis
      # and Cloud Storage leave by the default path.
      vpc_access {
        network_interfaces {
          network    = module.psc_network.network_id
          subnetwork = module.psc_network.subnetwork_id
        }
        egress = "PRIVATE_RANGES_ONLY"
      }
    }
  }

  lifecycle {
    ignore_changes = [
      template[0].template[0].containers[0].image,
      client,
      client_version,
    ]
  }

  depends_on = [
    google_project_iam_member.ai_cloudsql_client,
    google_project_iam_member.ai_cloudsql_login,
    google_sql_provision_script.ai_sessions_revoke_public_connect,
    google_sql_provision_script.ai_sessions_schema_grant,
  ]
}

# The deploy workflow's `gcloud run jobs update --image`. The deployer's actAs
# on the Jobs' runtime account comes with module.ai_service.
resource "google_cloud_run_v2_job_iam_member" "harness_maintenance_deployer_run_developer" {
  for_each = google_cloud_run_v2_job.harness_maintenance

  project  = each.value.project
  location = each.value.location
  name     = each.value.name
  role     = "roles/run.developer"
  member   = "serviceAccount:${data.google_service_account.ai_deployer.email}"
}

output "harness_maintenance_job_names" {
  description = "Name of each harness maintenance Job, keyed by tool."
  value       = { for tool, job in google_cloud_run_v2_job.harness_maintenance : tool => job.name }
}

output "harness_maintenance_job_list" {
  description = "Names of the harness maintenance Jobs, separated by spaces. dfo-ai's JOBS_HARNESS_MAINTENANCE in the production GitHub Environment."
  value       = join(" ", [for job in google_cloud_run_v2_job.harness_maintenance : job.name])
}
