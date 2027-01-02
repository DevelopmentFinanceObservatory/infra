terraform {
  required_version = ">= 1.5"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 5.11.0"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

resource "google_project_service" "apis" {
  for_each = toset([
    "sqladmin.googleapis.com",
    "iamcredentials.googleapis.com",
  ])
  service            = each.key
  disable_on_destroy = false
}

# A provision script authenticates as the identity that calls it, so the service
# account that runs `terraform apply` needs to exist as a Cloud SQL IAM database
# user on this instance.
data "google_service_account" "applier" {
  account_id = "dfo-infra-applier@${var.project_id}.iam.gserviceaccount.com"
}

# One instance for the environment, with one database per component. Postgres
# blocks cross-database queries without dblink or an FDW, so sharing the server
# never lets one tenant read another's tables.
resource "google_sql_database_instance" "platform" {
  name             = "${var.namespace}-platform-postgres"
  project          = var.project_id
  region           = var.region
  database_version = "POSTGRES_18"

  # Terraform's guard against a destroy or a replace.
  # settings.deletion_protection_enabled below is the API's, and it survives a
  # config edit that drops this one. Recreating the instance takes two applies,
  # the first to clear both flags and the second to destroy.
  deletion_protection = true

  settings {
    tier    = var.tier
    edition = "ENTERPRISE"

    # ZONAL has no standby, so a zone fault stops every reader of this instance.
    availability_type = var.availability_type

    deletion_protection_enabled = true

    ip_configuration {
      # No public IP and no VPC. Each consumer reaches the instance through a
      # forwarding rule in its own stack against the PSC service attachment.
      ipv4_enabled = false

      ssl_mode = "ENCRYPTED_ONLY"

      psc_config {
        psc_enabled               = true
        allowed_consumer_projects = var.allowed_consumer_projects
      }
    }

    backup_configuration {
      enabled                        = true
      point_in_time_recovery_enabled = true
    }

    database_flags {
      # Built-in users (e.g. postgres) stay enabled for migrations.
      name  = "cloudsql.iam_authentication"
      value = "on"
    }

    database_flags {
      # Cloud SQL derives this value from instance memory when the flag is
      # unset, so pinning it keeps the connection budget fixed through a tier
      # change. Changing the value restarts the instance. The budget is sum(pool
      # size * max instances) + reserve <= max_connections, with service-level
      # instance caps, which count the revisions that receive traffic:
      #   apis        12 * 5 = 60  (datasets pool 10 + presentation pool 2)
      #   worker      10 * 4 = 40
      #   website     11 * 5 = 55  (main pool 5, and three pools of 2)
      #   ai          10 * 2 = 20
      #   maintenance 10 * 3 = 30  (two tasks run every five minutes, and one more)
      #   reserve          10      (migrations and the built-in users)
      # That sums to 215, against 200 in dev and 300 in prod. Pools open
      # connections on demand, so the sum is reached only with every pool full.
      # Ten API instances (apis_max_instances) bring it to 275. In a rollout the
      # instances of the old revision keep their connections while they finish
      # their requests, at most the service's own line once more (120 for ten).
      name  = "max_connections"
      value = tostring(var.max_connections)
    }

    # Cloud SQL rejects record_client_address on an instance with PSC
    # connectivity, so it stays at its default of false.
    insights_config {
      query_insights_enabled  = true
      query_plans_per_minute  = 5
      query_string_length     = 1024
      record_application_tags = true
    }

    # Lets google_sql_provision_script run SQL with no network path to the
    # PSC-only instance. The flag grants nothing by itself: a caller still needs
    # cloudsql.instances.executeSql in IAM and a Postgres role to run as.
    data_api_access = "ALLOW_DATA_API"
  }

  depends_on = [google_project_service.apis]
}

# `cloudsqlsuperuser` lets the applier run a tenant's
# google_sql_provision_script: REVOKE or GRANT on a database needs its owner or
# a superuser, and a new IAM user has no privileges. It also lets the applier
# read every database on the instance. That adds little, since the applier's
# roles/cloudsql.admin and roles/secretmanager.admin already let it drop any of
# them, reset the postgres password, and read the migrator password.
resource "google_sql_user" "applier" {
  name           = trimsuffix(data.google_service_account.applier.email, ".gserviceaccount.com")
  instance       = google_sql_database_instance.platform.name
  type           = "CLOUD_IAM_SERVICE_ACCOUNT"
  database_roles = ["cloudsqlsuperuser"]

  deletion_policy = "ABANDON"
}

# Every Postgres database starts with CONNECT granted to PUBLIC, so without this
# revoke any role on the instance could open a session against `postgres`. Each
# tenant database has the same revoke in its own stack, since CREATE DATABASE
# does not copy a template's pg_database ACL.
#
# The GRANT must run first. Every provision script here connects to `postgres`,
# including any that would undo this one, so the applier's CONNECT has to rest
# on something other than PUBLIC before PUBLIC loses it. The Data API documents
# no transaction around a sequence of statements, and stopping after the GRANT
# locks nobody out.
resource "google_sql_provision_script" "postgres_revoke_public_connect" {
  project     = var.project_id
  instance    = google_sql_database_instance.platform.name
  database    = "postgres"
  description = "Revokes PUBLIC's default CONNECT on the instance's own postgres database, keeping it for the applier that runs every provision script on this instance."

  script = <<-SQL
    GRANT CONNECT ON DATABASE "postgres" TO "${google_sql_user.applier.name}";
    REVOKE CONNECT ON DATABASE "postgres" FROM PUBLIC;
  SQL
}
