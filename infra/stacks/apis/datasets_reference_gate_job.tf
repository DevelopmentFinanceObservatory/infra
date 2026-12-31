# The Cloud Run Job behind dfo-apis's `datasets-maintenance reference-gate`
# task. dfo-ai's deploy workflow executes it before an ai image that replays
# recipe version 2 alone takes traffic, and dfo-apis's recipe cutover runbook
# (dfo-apis deploy/README.md, "Recipe migration to schema version 2") runs it
# by hand. The task lists every card and live share slot drawing a frame and
# exits 0 only when each is served or named in REFERENCE_GATE_ACCEPTS, and no
# stored recipe row is left for the sweep to settle.
#
# The Job's command and arguments are fixed here and its exceptions are an
# env var of its own definition, so an execution without overrides can run
# the gate and nothing else, and the caller needs run.jobs.run alone. It runs
# as its own identity, which reads both databases and the artifact buckets and
# writes none of them: unlike the maintenance Job, which runs as the apis
# runtime identity with DML on both schemas.

# Exceptions the gate accepts, per environment: dfo-apis's `--accept` form of
# `list-frame-references`, `SPEC_ID@CONTENT_VERSION=DISPOSITION`, one entry
# per frame pair. dfo-apis parses them; a malformed entry makes the task exit
# 2, so the gate refuses rather than passes.
variable "datasets_reference_gate_accepts" {
  description = "Frame pairs the reference gate accepts, each `SPEC_ID@CONTENT_VERSION=DISPOSITION`, set on the Job as REFERENCE_GATE_ACCEPTS. The owner of the references settles each one."
  type        = list(string)
  default     = []
}

# The same exceptions as one Cloud Storage object, read by the task when set.
variable "datasets_reference_gate_accepts_uri" {
  description = "Cloud Storage object holding the reference gate's accepted exceptions, as `gs://bucket/object#GENERATION`, set on the Job as REFERENCE_GATE_ACCEPTS_URI. The object lives in the pinned bucket. The owner of the references settles each entry. Empty leaves the variable unset."
  type        = string
  default     = ""
}

resource "google_service_account" "datasets_reference_gate" {
  project      = var.project_id
  account_id   = "${var.namespace}-reference-gate"
  display_name = "Datasets reference gate Job (read-only)"
  description  = "Runs datasets-maintenance reference-gate; reads the datasets and presentation databases and the artifact buckets, writes none of them"
}

# Object metadata reads on both artifact tiers: the task checks that each
# drawable frame's object is still in its bucket. objectViewer carries get
# and list, and no create or delete.
resource "google_storage_bucket_iam_member" "datasets_reference_gate_working_viewer" {
  bucket = var.datasets_working_bucket_name
  role   = "roles/storage.objectViewer"
  member = google_service_account.datasets_reference_gate.member
}

resource "google_storage_bucket_iam_member" "datasets_reference_gate_pinned_viewer" {
  bucket = var.datasets_pinned_bucket_name
  role   = "roles/storage.objectViewer"
  member = google_service_account.datasets_reference_gate.member
}

# The connection and IAM login grants datasets_access.tf gives the runtime
# identity, for the same project-scoped reason it records: the custom login
# role leaves out the Data API's executeSql.
resource "google_project_iam_member" "datasets_reference_gate_cloudsql_client" {
  project = var.project_id
  role    = "roles/cloudsql.client"
  member  = google_service_account.datasets_reference_gate.member
}

resource "google_project_iam_member" "datasets_reference_gate_cloudsql_instance_user" {
  project = var.project_id
  role    = google_project_iam_custom_role.cloudsql_login_only.id
  member  = google_service_account.datasets_reference_gate.member
}

resource "google_sql_user" "datasets_reference_gate" {
  name     = trimsuffix(google_service_account.datasets_reference_gate.email, ".gserviceaccount.com")
  instance = var.platform_postgres_instance_name
  type     = "CLOUD_IAM_SERVICE_ACCOUNT"

  deletion_policy = "ABANDON"
}

locals {
  # The role dfo-apis's migrations grant the gate's reads to: dataset_store's
  # 0053_reference_gate_reader.sql grants SELECT on the nine `datasets` tables
  # the gate reads, and presentation_store's 0021_reference_gate_reader.sql
  # the five `presentation` tables, each with USAGE on its schema. One name in
  # every tier, so the migrations need no templating. Roles are instance-wide
  # in Postgres, and both databases sit on the one platform instance.
  datasets_reference_gate_reader_role = "reference_gate_reader"
}

# Creates the read-only role and makes the gate's IAM user a member, as
# website/event_export.tf does for its exporter. Every privilege sits on the
# role: CONNECT on both databases here, and USAGE and SELECT from dfo-apis's
# migrations, which own the schemas and tables. Those migrations fail while
# the role is missing, so this stack applies before an apis release carrying
# them. The `dcp` stack revokes PUBLIC's CONNECT on both databases, so the
# role's CONNECT is the user's only way in. Postgres has no CREATE ROLE IF NOT
# EXISTS, so the DO block keeps a re-run from failing. The script connects to
# `postgres`, as runtime_connect does, since roles and pg_database are shared
# catalogs. The applier creates the role, and Postgres 16 and later give a
# CREATEROLE creator ADMIN OPTION on it, which the GRANT to the user needs.
resource "google_sql_provision_script" "datasets_reference_gate_read" {
  project     = var.project_id
  instance    = var.platform_postgres_instance_name
  database    = "postgres"
  description = "Creates the NOLOGIN role ${local.datasets_reference_gate_reader_role} if absent, grants it CONNECT on the datasets and presentation databases, and grants it to the reference gate's IAM user."

  script = <<-SQL
    DO $$
    BEGIN
      IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '${local.datasets_reference_gate_reader_role}') THEN
        CREATE ROLE "${local.datasets_reference_gate_reader_role}" NOLOGIN;
      END IF;
    END
    $$;
    GRANT CONNECT ON DATABASE "${var.datasets_database_name}" TO "${local.datasets_reference_gate_reader_role}";
    GRANT CONNECT ON DATABASE "${var.presentation_database_name}" TO "${local.datasets_reference_gate_reader_role}";
    GRANT "${local.datasets_reference_gate_reader_role}" TO "${google_sql_user.datasets_reference_gate.name}";
  SQL
}

resource "google_cloud_run_v2_job" "datasets_reference_gate" {
  name     = "${var.namespace}-datasets-reference-gate"
  location = var.region
  project  = var.project_id

  deletion_protection = var.stateless_deletion_protection

  template {
    template {
      service_account = google_service_account.datasets_reference_gate.email

      # The gate reads and writes nothing, so a failed execution is run again
      # by its caller.
      max_retries = 0
      timeout     = "3600s"

      containers {
        image   = coalesce(var.datasets_maintenance_bootstrap_image, local.live_apis_image)
        command = ["datasets-maintenance"]
        args    = ["reference-gate"]

        # The /v2 settings and the first-party accounts, identical to the API service's.
        dynamic "env" {
          for_each = local.v2_container_env
          content {
            name  = env.key
            value = env.value
          }
        }
        # The task reads every unswept recipe body at once, as the sweep
        # does on the maintenance Job.
        resources {
          limits = {
            cpu    = "1"
            memory = "4Gi"
          }
        }

        env {
          name  = "REFERENCE_GATE_ACCEPTS"
          value = join(" ", var.datasets_reference_gate_accepts)
        }

        dynamic "env" {
          for_each = var.datasets_reference_gate_accepts_uri != "" ? [1] : []
          content {
            name  = "REFERENCE_GATE_ACCEPTS_URI"
            value = var.datasets_reference_gate_accepts_uri
          }
        }

        # The two artifact tiers, under the names and values the apis service
        # reads (main.tf). The gate reads a v2 version's files at the tier
        # dfo-apis's keeping.file_location gives, the pinned bucket for a
        # kept version and the working bucket otherwise, through the
        # objectViewer grants above.
        env {
          name  = "DATASETS_ARTIFACT_BUCKET_WORKING"
          value = var.datasets_working_bucket_name
        }

        env {
          name  = "DATASETS_ARTIFACT_BUCKET_PINNED"
          value = var.datasets_pinned_bucket_name
        }

        # The maintenance Job's connection settings, logging in as this
        # Job's own IAM user.
        env {
          name  = "DATASET_STORE_INSTANCE_CONNECTION_NAME"
          value = var.platform_postgres_connection_name
        }

        env {
          name  = "DATASET_STORE_RUNTIME_DB_USER"
          value = google_sql_user.datasets_reference_gate.name
        }

        env {
          name  = "PRESENTATION_STORE_INSTANCE_CONNECTION_NAME"
          value = var.platform_postgres_connection_name
        }

        env {
          name  = "PRESENTATION_STORE_RUNTIME_DB_USER"
          value = google_sql_user.datasets_reference_gate.name
        }
      }

      vpc_access {
        network_interfaces {
          network    = module.psc_network.network_id
          subnetwork = module.psc_network.subnetwork_id
        }
        egress = "PRIVATE_RANGES_ONLY"
      }
    }
  }

  # dfo-apis's recipe cutover runbook points the Job at an image that holds
  # the task; the apis deploy workflow leaves it alone.
  lifecycle {
    ignore_changes = [
      template[0].template[0].containers[0].image,
      client,
      client_version,
    ]
  }

  depends_on = [
    google_storage_bucket_iam_member.datasets_reference_gate_working_viewer,
    google_storage_bucket_iam_member.datasets_reference_gate_pinned_viewer,
    google_project_iam_member.datasets_reference_gate_cloudsql_client,
    google_project_iam_member.datasets_reference_gate_cloudsql_instance_user,
    google_sql_provision_script.datasets_reference_gate_read,
  ]
}

# dfo-ai's deployer executes the Job and waits for the execution.
# roles/run.invoker carries run.jobs.run, which an execution without
# overrides needs, and no runWithOverrides; roles/run.viewer carries the get
# and list permissions `--wait` polls with. Neither lets it change the Job.
resource "google_cloud_run_v2_job_iam_member" "datasets_reference_gate_ai_deployer" {
  for_each = toset(["roles/run.invoker", "roles/run.viewer"])

  project  = google_cloud_run_v2_job.datasets_reference_gate.project
  location = google_cloud_run_v2_job.datasets_reference_gate.location
  name     = google_cloud_run_v2_job.datasets_reference_gate.name
  role     = each.value
  member   = "serviceAccount:${data.google_service_account.ai_deployer.email}"
}

# The apis deployer points the Job at a new image, as it does the
# maintenance Job, and attaches this identity to it.
resource "google_cloud_run_v2_job_iam_member" "datasets_reference_gate_deployer_run_developer" {
  project  = google_cloud_run_v2_job.datasets_reference_gate.project
  location = google_cloud_run_v2_job.datasets_reference_gate.location
  name     = google_cloud_run_v2_job.datasets_reference_gate.name
  role     = "roles/run.developer"
  member   = "serviceAccount:${data.google_service_account.apis_deployer.email}"
}

resource "google_service_account_iam_member" "datasets_reference_gate_deployer_act_as" {
  service_account_id = google_service_account.datasets_reference_gate.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${data.google_service_account.apis_deployer.email}"
}

output "datasets_reference_gate_job_name" {
  description = "Name of the reference gate Job. Execute it with `gcloud run jobs execute <name> --wait`; it takes no arguments."
  value       = google_cloud_run_v2_job.datasets_reference_gate.name
}
