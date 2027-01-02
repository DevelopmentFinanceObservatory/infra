# Runs dfo-apis's `datasets-maintenance reference-gate`. dfo-ai's deploy
# workflow executes it before an ai image that replays recipe version 2 alone
# takes traffic, and dfo-apis's recipe cutover runbook (deploy/README.md,
# "Recipe migration to schema version 2") runs it by hand. It exits 0 only when
# every frame that a card or live share slot draws is served or named in
# REFERENCE_GATE_ACCEPTS, and no stored recipe row is left to settle.
# The command, arguments and exceptions are fixed here, so a caller with
# run.jobs.run alone can run the gate and nothing else. Its identity reads both
# databases and the artifact buckets and writes neither.

# One entry per frame pair. A malformed entry makes the task exit 2, so the gate
# refuses.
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

# The task checks that each drawable frame's object is in its bucket.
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

# The custom login role leaves out executeSql (datasets_access.tf).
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
  # dfo-apis's migrations grant this role its reads: dataset_store
  # 0053_reference_gate_reader.sql and presentation_store
  # 0021_reference_gate_reader.sql. They name it literally, so it is the same in
  # every environment.
  datasets_reference_gate_reader_role = "reference_gate_reader"
}

# Those migrations fail while the role is missing, so this stack applies before
# the apis release that has them. `dcp` revokes PUBLIC's CONNECT on both
# databases, so the role's CONNECT is the user's only way in. Postgres has no
# CREATE ROLE IF NOT EXISTS, hence the DO block. The GRANT to the user needs
# ADMIN OPTION on the role, which Postgres 16 and later give its creator, the
# applier.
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

      # The gate writes nothing, so its caller can run it again.
      max_retries = 0
      timeout     = "3600s"

      containers {
        image   = coalesce(var.datasets_maintenance_bootstrap_image, local.live_apis_image)
        command = ["datasets-maintenance"]
        args    = ["reference-gate"]

        dynamic "env" {
          for_each = local.v2_container_env
          content {
            name  = env.key
            value = env.value
          }
        }
        # The task reads every unswept recipe body at once.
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

        env {
          name  = "DATASETS_ARTIFACT_BUCKET_WORKING"
          value = var.datasets_working_bucket_name
        }

        env {
          name  = "DATASETS_ARTIFACT_BUCKET_PINNED"
          value = var.datasets_pinned_bucket_name
        }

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

  # The runbook points the Job at an image that has the task. The apis deploy
  # workflow leaves it alone.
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

# run.invoker runs the Job without overrides, and run.viewer lets `--wait` poll.
# Neither can change the Job.
resource "google_cloud_run_v2_job_iam_member" "datasets_reference_gate_ai_deployer" {
  for_each = toset(["roles/run.invoker", "roles/run.viewer"])

  project  = google_cloud_run_v2_job.datasets_reference_gate.project
  location = google_cloud_run_v2_job.datasets_reference_gate.location
  name     = google_cloud_run_v2_job.datasets_reference_gate.name
  role     = each.value
  member   = "serviceAccount:${data.google_service_account.ai_deployer.email}"
}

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
