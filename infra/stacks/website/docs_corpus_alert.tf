# The site stays up when it refuses a corpus version, so this metric is the only
# alert that a published corpus is not reaching readers.

resource "google_logging_metric" "docs_corpus_refused" {
  name    = "${local.website_name}-docs-corpus-refused"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_revision"
    resource.labels.service_name="${module.website_service.service_name}"
    resource.labels.location="${var.region}"
    jsonPayload.message="docs_corpus_refused"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# Waits out the metric's propagation to Cloud Monitoring. The apis stack's
# graph_release.tf explains the 404 a plain depends_on leaves open.
resource "time_sleep" "docs_corpus_metric_propagation" {
  depends_on = [google_logging_metric.docs_corpus_refused]
  triggers = {
    metrics = google_logging_metric.docs_corpus_refused.name
  }
  create_duration = "120s"
}

# Every pointer check logs the refusal again while current.json names the
# refused version, so a bad publish keeps the incident open until a good version
# replaces it.
resource "google_monitoring_alert_policy" "docs_corpus_refused" {
  project      = var.project_id
  display_name = "Docs corpus version refused on ${local.website_name}"
  combiner     = "OR"

  depends_on = [time_sleep.docs_corpus_metric_propagation]

  # ALIGN_COUNT would count the zero sample Cloud Logging writes beside each
  # non-zero one.
  conditions {
    display_name = "docs_corpus_refused logged"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.docs_corpus_refused.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period     = "300s"
        per_series_aligner   = "ALIGN_SUM"
        cross_series_reducer = "REDUCE_SUM"
        group_by_fields      = ["resource.label.service_name"]
      }
    }
  }

  documentation {
    mime_type = "text/markdown"
    content   = <<-EOT
      ${module.website_service.service_name} refused a docs corpus version from the `${google_storage_bucket.docs_corpus.name}` bucket. A running instance keeps serving the version it has, and a new instance loads the pointer's previous version, so the docs pages are live but out of date until a good version is published. If the previous version is refused too, a new instance answers 500 on /docs.

      Read which version and why: `gcloud logging read 'resource.type="cloud_run_revision" AND resource.labels.service_name="${module.website_service.service_name}" AND jsonPayload.message="docs_corpus_refused"' --project=${var.project_id} --freshness=1d --limit=20 --format='table(timestamp,jsonPayload.stage,jsonPayload.version,jsonPayload.live_version,jsonPayload.reason)'`. `version` is the refused version, `live_version` is the one being served, `stage` is the step that refused it, and `reason` says why.

      Check the pointer and the version it names: `gcloud storage cat gs://${google_storage_bucket.docs_corpus.name}/current.json` and `gcloud storage ls gs://${google_storage_bucket.docs_corpus.name}/versions/<version>/`. Fix the corpus in the dfo-docs repository and publish a new version, or point `current.json` back at a good one. The next poll loads it, and the incident closes an hour after the last line.
    EOT
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "3600s"
  }
}

# The website checks the pointer only on a docs request, so a site without
# visitors would neither load a new version nor repeat a refusal line.
# /api/docs/corpus awaits the check before it answers, while a docs page's check
# may be throttled with the instance (cpu_idle). The route answers 503 while the
# live version differs from the pointer's, so this check also fails while a
# refused version is named.
resource "google_monitoring_uptime_check_config" "docs" {
  project      = var.project_id
  display_name = "${local.website_name} docs corpus"
  timeout      = "10s"
  period       = "300s"

  http_check {
    path           = "/api/docs/corpus"
    use_ssl        = true
    validate_ssl   = true
    request_method = "GET"

    accepted_response_status_codes {
      status_class = "STATUS_CLASS_2XX"
    }
  }

  monitored_resource {
    type = "uptime_url"
    labels = {
      project_id = var.project_id
      host       = trimsuffix(trimprefix(var.website_url, "https://"), "/")
    }
  }
}
