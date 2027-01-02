terraform {
  required_version = ">= 1.9"

  required_providers {
    google = {
      # The cap keeps this root on 7.x with the other prod roots until they move
      # together.
      source  = "hashicorp/google"
      version = ">= 5.11.0, < 8.0.0"
    }
    time = {
      source  = "hashicorp/time"
      version = ">= 0.9.0"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

data "google_project" "this" {}

resource "google_project_service" "apis" {
  for_each = toset([
    "logging.googleapis.com",
    "bigquery.googleapis.com",
  ])
  service            = each.key
  disable_on_destroy = false
}

# Every source lands in the EU multi-region, so that one query in
# `dfo_reporting` can read them all. Cloud Logging and BigQuery spell the
# location differently.
locals {
  log_location      = "eu"
  bigquery_location = "EU"
}

# Read from a hand-made secret, which scripts/bootstrap-principals.sh writes.
module "principals" {
  source = "../../modules/principals-secret"

  project_id = var.project_id
  namespace  = var.namespace
  stack      = "telemetry"
}

locals {
  principals = module.principals.principals
}

# A project binding is one per member and role, so roles/bigquery.jobUser is
# granted once per label over the union of the two objects. The precondition
# refuses a label that names two members, and a member under two labels: either
# would put one binding under two instances, and destroying one would revoke the
# other.
locals {
  people_job_user_principals = {
    for label in setunion(nonsensitive(keys(local.principals.readers)), nonsensitive(keys(local.principals.analytics_developers))) :
    label => try(local.principals.readers[label], local.principals.analytics_developers[label])
  }

  people_job_user_labels_consistent = nonsensitive(alltrue([
    for label, member in local.principals.analytics_developers :
    contains(keys(local.principals.readers), label) ? local.principals.readers[label] == member : !contains(values(local.principals.readers), member)
  ]))
}

resource "google_project_iam_member" "people_job_user" {
  for_each = local.people_job_user_principals

  project = var.project_id
  role    = "roles/bigquery.jobUser"
  member  = each.value

  lifecycle {
    precondition {
      condition     = local.people_job_user_labels_consistent
      error_message = "A member listed in both readers and analytics_developers must carry the same label in each, and a label in both must name the same member."
    }
  }
}

moved {
  from = google_project_iam_member.reporting_readers_job_user
  to   = google_project_iam_member.people_job_user
}
