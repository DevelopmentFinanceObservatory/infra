# The two hourly export Jobs fill datasets that the analytics dbt build reads.
# They belong to the website and ai stacks, and this stack names them by their
# fixed names.

# A Slack channel made by hand in the console, so this stack has no address.
# With the variable null, the policies record incidents and notify no one.
data "google_monitoring_notification_channel" "alerts" {
  count = var.alert_notification_channel == null ? 0 : 1

  project      = var.project_id
  display_name = var.alert_notification_channel
}

locals {
  alert_notification_channels = data.google_monitoring_notification_channel.alerts[*].name

  export_jobs = {
    website_export  = "${var.namespace}-website-export"
    langfuse_export = "${var.namespace}-langfuse-export"
  }
}

resource "google_monitoring_alert_policy" "export_job_failed" {
  for_each = local.export_jobs

  project      = var.project_id
  display_name = "${each.value} Job execution failed"
  combiner     = "OR"

  conditions {
    display_name = "${each.value} execution completed as failed"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND resource.labels.job_name=\"${each.value}\" AND resource.labels.location=\"${var.region}\" AND metric.type=\"run.googleapis.com/job/completed_execution_count\" AND metric.labels.result=\"failed\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "900s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "3600s"
  }
}

# A Job whose trigger stops runs no execution, so the policy above stays quiet.
# This one fires after three hours with no success, whatever the cause. It is a
# policy of its own because an `auto_close` shorter than the absence would close
# the incident while no execution succeeds. The PromQL condition also fires when
# the series is absent, so it catches a Job that has never succeeded. A
# `condition_absent` misses that, because it needs a data point written after
# the policy is created.
resource "google_monitoring_alert_policy" "export_job_not_succeeding" {
  for_each = local.export_jobs

  project      = var.project_id
  display_name = "${each.value} Job not succeeding"
  combiner     = "OR"

  conditions {
    display_name = "no succeeded ${each.value} execution in 3 hours"

    condition_prometheus_query_language {
      query               = "(sum(sum_over_time(run_googleapis_com:job_completed_execution_count{monitored_resource=\"cloud_run_job\",job_name=\"${each.value}\",location=\"${var.region}\",result=\"succeeded\"}[3h])) < 1) or absent_over_time(run_googleapis_com:job_completed_execution_count{monitored_resource=\"cloud_run_job\",job_name=\"${each.value}\",location=\"${var.region}\",result=\"succeeded\"}[3h])"
      duration            = "0s"
      evaluation_interval = "300s"
    }
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "604800s"
  }
}

# The service logs the warning on citation, and maintenance repeats it after
# measuring retained versions.
resource "google_monitoring_alert_policy" "permanent_bytes_over_budget" {
  project               = var.project_id
  display_name          = "${var.namespace} permanent dataset bytes over budget"
  combiner              = "OR"
  severity              = "WARNING"
  notification_channels = local.alert_notification_channels

  conditions {
    display_name = "Permanent dataset byte budget reached"
    condition_matched_log {
      filter = <<-EOT
        resource.labels.location="${var.region}"
        (
          (resource.type="cloud_run_revision" AND resource.labels.service_name="${var.namespace}-apis")
          OR (resource.type="cloud_run_job" AND resource.labels.job_name="${var.namespace}-datasets-maintenance")
        )
        (
          jsonPayload.message="permanent_bytes_over_budget"
          OR textPayload:"permanent_bytes_over_budget"
        )
      EOT
    }
  }

  alert_strategy {
    auto_close = "604800s"
    notification_rate_limit {
      period = "3600s"
    }
  }

  documentation {
    mime_type = "text/markdown"
    content   = "Cited versions and their inputs have reached the permanent dataset storage budget. Inspect the matching API or maintenance log and compare the retained byte count against the configured budget."
  }
}
