# The dev and prod roots link this file. A root that leaves it out keeps the Job
# in library_share_check.tf and runs it only by hand.

resource "google_service_account" "website_library_share_check_scheduler" {
  account_id   = "${var.namespace}-website${local.tier_suffix_short}-libchk-sch"
  display_name = "Website Library share check Job Cloud Scheduler trigger (${var.tier})"
}

# The trigger passes no overrides, so roles/run.invoker is enough.
resource "google_cloud_run_v2_job_iam_member" "website_library_share_check_scheduler_invoker" {
  project  = google_cloud_run_v2_job.website_library_share_check.project
  location = google_cloud_run_v2_job.website_library_share_check.location
  name     = google_cloud_run_v2_job.website_library_share_check.name
  role     = "roles/run.invoker"
  member   = google_service_account.website_library_share_check_scheduler.member
}

# 06:00 UTC, so a failure opens an incident at the start of the European working
# day.
resource "google_cloud_scheduler_job" "website_library_share_check" {
  name      = "${local.library_share_check_name}-tick"
  project   = var.project_id
  region    = var.region
  schedule  = "0 6 * * *"
  time_zone = "Etc/UTC"

  http_target {
    http_method = "POST"
    uri         = "https://${var.region}-run.googleapis.com/apis/run.googleapis.com/v1/namespaces/${var.project_id}/jobs/${google_cloud_run_v2_job.website_library_share_check.name}:run"

    oauth_token {
      service_account_email = google_service_account.website_library_share_check_scheduler.email
      scope                 = "https://www.googleapis.com/auth/cloud-platform"
    }
  }

  depends_on = [
    google_project_service.apis,
    google_cloud_run_v2_job_iam_member.website_library_share_check_scheduler_invoker,
  ]
}

# dfo-website's docs/development.md ("Library share check") keeps the event name
# fixed for this filter. A run that cannot reach the database or lacks a setting
# logs one line with class `check_failed`.
resource "google_logging_metric" "library_share_check_failed" {
  name    = "${local.website_name}-library-share-check-failed"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.website_library_share_check.name}"
    resource.labels.location="${var.region}"
    jsonPayload.event="library_share_check_failed"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# Waits out the metric's propagation to Cloud Monitoring. The apis stack's
# graph_release.tf explains the 404 a plain depends_on leaves open.
resource "time_sleep" "library_share_check_metric_propagation" {
  depends_on = [google_logging_metric.library_share_check_failed]
  # A new metric replaces the sleep, so the policies wait for it. depends_on
  # alone leaves an existing sleep in place.
  triggers = {
    metrics = google_logging_metric.library_share_check_failed.name
  }
  create_duration = "120s"
}

# Two conditions, since each catches what the other can miss. The failure lines
# name every broken read. The failed execution count catches a run that dies
# before it logs: an import error, an OOM kill, the timeout, or the bootstrap
# image an unmoved Job still runs.
resource "google_monitoring_alert_policy" "library_share_check_failed" {
  project      = var.project_id
  display_name = "Library share check failed on ${local.website_name}"
  combiner     = "OR"

  depends_on = [time_sleep.library_share_check_metric_propagation]

  # ALIGN_COUNT would count the zero sample Cloud Logging writes beside each
  # non-zero one.
  conditions {
    display_name = "library_share_check_failed logged"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.library_share_check_failed.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "900s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  conditions {
    display_name = "Library share check Job execution failed"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND resource.labels.job_name=\"${google_cloud_run_v2_job.website_library_share_check.name}\" AND resource.labels.location=\"${var.region}\" AND metric.type=\"run.googleapis.com/job/completed_execution_count\" AND metric.labels.result=\"failed\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "900s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  documentation {
    mime_type = "text/markdown"
    content   = <<-EOT
      A published Library artifact on ${local.website_name} did not read as its page reads it, or the daily check could not run. In Logs Explorer, filter on `resource.type="cloud_run_job" resource.labels.job_name="${google_cloud_run_v2_job.website_library_share_check.name}" jsonPayload.event="library_share_check_failed"`. Each line names the artifact's `slug`, its `share`, the `slot` (null for the share itself) and a `class`.

      `share_gone` means the share answers 404 and the page shows nothing. `frame_unavailable` means dfo-apis cannot draw a slot's frame. `no_rows` means a live slot answers with no rows. `refused` is any other refusal. `transient` failed twice, 30 seconds apart. `check_failed` means the run could not start its reads; its `code` names the missing setting or the database error.

      No failure line with a failed execution means the run died before it logged. Read the Job's last lines with `gcloud logging read 'resource.type="cloud_run_job" AND resource.labels.job_name="${google_cloud_run_v2_job.website_library_share_check.name}"' --project=${var.project_id} --freshness=1d --limit=50`, and list its executions with `gcloud run jobs executions list --job=${google_cloud_run_v2_job.website_library_share_check.name} --region=${var.region} --project=${var.project_id}`. An execution of `gcr.io/cloudrun/hello` means the deploy has not yet moved the Job's image. Run the check again with `gcloud run jobs execute ${google_cloud_run_v2_job.website_library_share_check.name} --region=${var.region} --project=${var.project_id} --wait`.
    EOT
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "3600s"
  }
}

# A separate policy, so its incident closes on its own timer. 26 hours is the
# daily schedule plus two hours of run time and slack. It reads the Cloud Run
# system metric because Cloud Monitoring refuses a PromQL lookback past 1d1h on
# a log-based metric. It also returns 1 when the series is absent, which a
# condition_absent misses for a Job that has never completed, so a policy
# created before the first run opens within minutes and closes after the first
# completed run.
resource "google_monitoring_alert_policy" "library_share_check_not_running" {
  project      = var.project_id
  display_name = "Library share check not running on ${local.website_name}"
  combiner     = "OR"

  conditions {
    display_name = "no completed Library share check execution in 26 hours"

    condition_prometheus_query_language {
      query               = "(sum(sum_over_time(run_googleapis_com:job_completed_execution_count{monitored_resource=\"cloud_run_job\",job_name=\"${google_cloud_run_v2_job.website_library_share_check.name}\",location=\"${var.region}\"}[26h])) < 1) or absent_over_time(run_googleapis_com:job_completed_execution_count{monitored_resource=\"cloud_run_job\",job_name=\"${google_cloud_run_v2_job.website_library_share_check.name}\",location=\"${var.region}\"}[26h])"
      duration            = "0s"
      evaluation_interval = "300s"
    }
  }

  documentation {
    mime_type = "text/markdown"
    content   = <<-EOT
      No execution of ${google_cloud_run_v2_job.website_library_share_check.name} has completed in 26 hours. Check that the Scheduler job ${google_cloud_scheduler_job.website_library_share_check.name} is enabled and its last attempt succeeded (`gcloud scheduler jobs describe ${google_cloud_scheduler_job.website_library_share_check.name} --location=${var.region} --project=${var.project_id}`), then list the Job's executions with `gcloud run jobs executions list --job=${google_cloud_run_v2_job.website_library_share_check.name} --region=${var.region} --project=${var.project_id}`.
    EOT
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "604800s"
  }
}
