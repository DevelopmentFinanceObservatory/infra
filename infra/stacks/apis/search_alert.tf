# Alerting on search failures in the apis service: engine infrastructure
# errors in the service log, and 5xx answers on search and edited links in
# Cloud Run's request log. A revision can pass its startup probe and take
# traffic while every search fails, and these log metrics are then the only
# alert. A Gemini key that Gemini rejects is one such case: every resolve logs
# an engine infrastructure error and answers 503.

# The apis service logs one line at ERROR for every EngineInfraError a search
# route raises, such as Gemini rejecting the key or the graph answering 500,
# with the field `event` set to `search_engine_infra_error`. The streaming
# resolve and the JSON routes write it on different loggers with different
# message text, and both carry the field. Cloud Run parses the service's JSON
# log lines, so the field lands in jsonPayload.
resource "google_logging_metric" "search_engine_infra_error" {
  name    = "${var.namespace}-search-engine-infra-error"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_revision"
    resource.labels.service_name="${module.apis_service.service_name}"
    resource.labels.location="${var.region}"
    severity=ERROR
    jsonPayload.event="search_engine_infra_error"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# The request log also counts the 5xx answers that never reach the engine's
# error handler: a crash, a timeout at the Cloud Run front end, an instance
# that failed to start. The website's /api/legacy-search/search/resolve proxy
# sends /api/search/resolve to this service, and edited links use /internal/search/restore.
resource "google_logging_metric" "search_resolve_5xx" {
  name    = "${var.namespace}-search-resolve-5xx"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_revision"
    resource.labels.service_name="${module.apis_service.service_name}"
    resource.labels.location="${var.region}"
    log_id("run.googleapis.com/requests")
    httpRequest.requestMethod="POST"
    httpRequest.requestUrl=~"^(https?://[^/?#]+)?/((api|v2)/search/resolve|internal/search/restore)([?]|$)"
    httpRequest.status>=500
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# Waits out the log-based metrics' propagation to Cloud Monitoring before
# the alert policy names them; graph_release.tf explains the failure this avoids.
resource "time_sleep" "search_metric_propagation" {
  depends_on = [
    google_logging_metric.search_engine_infra_error,
    google_logging_metric.search_resolve_5xx,
  ]
  create_duration = "120s"
}

# Each condition sums its metric across the service's revisions over a rolling
# 5 minutes and opens at three or more, so a rollout that splits the failures
# between two revisions still counts them together. Search traffic is light
# and bursty: over the 14 days to 2026-10-24, prod served about 540 resolves
# a day. One or two failures in 5 minutes happened there 17 times outside
# outages and are left alone. Three or more happened only in outages: the
# graph answering 500 on /v2/resolve three times, and the rejected Gemini key,
# whose first 5 minutes held nine failed resolves. An outage therefore opens the incident with the
# first three searches that fail, inside 5 minutes while anyone is searching.
# An outage with no traffic fails no one and opens nothing until the next
# searches arrive.
resource "google_monitoring_alert_policy" "search_failing" {
  project      = var.project_id
  display_name = "Search failing on the apis service"
  combiner     = "OR"

  depends_on = [time_sleep.search_metric_propagation]

  conditions {
    display_name = "3 or more engine infrastructure errors in 5 minutes"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.search_engine_infra_error.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 2
      duration        = "0s"

      aggregations {
        alignment_period     = "300s"
        per_series_aligner   = "ALIGN_SUM"
        cross_series_reducer = "REDUCE_SUM"
        group_by_fields      = ["resource.label.service_name"]
      }
    }
  }

  conditions {
    display_name = "3 or more 5xx answers on search or edited links in 5 minutes"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.search_resolve_5xx.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 2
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
      Searches on ${module.apis_service.service_name} are failing. Read the service's errors: in Logs Explorer, filter on `resource.labels.service_name="${module.apis_service.service_name}" jsonPayload.event="search_engine_infra_error"` and read the cause after `Engine infrastructure error:`.

      `Gemini API error: 400 INVALID_ARGUMENT ... API key not valid`, 401 or 403 means Gemini rejects the key. The service reads the latest version of the `${data.google_secret_manager_secret.gemini.secret_id}` secret as GEMINI_API_KEY when an instance starts. Compare the version the failing revision started on with the one the previous revision ran on: `gcloud secrets versions list ${data.google_secret_manager_secret.gemini.secret_id} --project=${var.project_id}` shows when each was added, and `gcloud secrets versions access <version> --secret=${data.google_secret_manager_secret.gemini.secret_id} --project=${var.project_id} | wc -c` compares their lengths without printing the key. Add a corrected version or disable the bad one, then deploy a new revision so instances read it.

      A graph, SDMX or deadline cause points at that dependency instead.
    EOT
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "3600s"
  }
}

# Alerting on the rule that a search answer shows no figure from a withdrawn
# dataset. The service logs both lines at ERROR with the field `event` set to
# the name given below.
#
# `withholding_failed` is one part, answer or stream event that could not be
# rebuilt without its figures and went out bare, or not at all. No withdrawn
# figure is shown, but the code has a fault.
resource "google_logging_metric" "search_withholding_failed" {
  name    = "${var.namespace}-search-withholding-failed"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_revision"
    resource.labels.service_name="${module.apis_service.service_name}"
    resource.labels.location="${var.region}"
    severity=ERROR
    jsonPayload.event="withholding_failed"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# `withdrawn_datasets_stale` is a failed read of the set of withdrawn datasets
# once an instance's reads have failed for 2 minutes. The last set serves until
# it is 10 minutes old, so a takedown made meanwhile is not followed. After
# that the instance shows no figure at all.
resource "google_logging_metric" "search_withdrawn_datasets_stale" {
  name    = "${var.namespace}-search-withdrawn-datasets-stale"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_revision"
    resource.labels.service_name="${module.apis_service.service_name}"
    resource.labels.location="${var.region}"
    severity=ERROR
    jsonPayload.event="withdrawn_datasets_stale"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# These metrics have a wait of their own, so adding them leaves the search
# failure policy's wait in place.
resource "time_sleep" "search_withheld_metric_propagation" {
  depends_on = [
    google_logging_metric.search_withholding_failed,
    google_logging_metric.search_withdrawn_datasets_stale,
  ]
  triggers = {
    metrics = join(",", [
      google_logging_metric.search_withholding_failed.name,
      google_logging_metric.search_withdrawn_datasets_stale.name,
    ])
  }
  create_duration = "120s"
}

# Any one line opens the incident, since no answer should fail to rebuild. The
# hour's window keeps one incident open over failures less than an hour apart.
resource "google_monitoring_alert_policy" "search_withholding_failed" {
  project      = var.project_id
  display_name = "Search could not rebuild an answer without withdrawn figures"
  combiner     = "OR"

  depends_on = [time_sleep.search_withheld_metric_propagation]

  conditions {
    display_name = "withholding_failed logged"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.search_withholding_failed.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period     = "3600s"
        per_series_aligner   = "ALIGN_SUM"
        cross_series_reducer = "REDUCE_SUM"
        group_by_fields      = ["resource.label.service_name"]
      }
    }
  }

  documentation {
    mime_type = "text/markdown"
    content   = <<-EOT
      Search on ${module.apis_service.service_name} could not rebuild an answer without the figures of a withdrawn dataset. The figures were not shown. The reader got a bare answer, or lost part of one.

      Read where it failed: `gcloud logging read 'resource.type="cloud_run_revision" AND resource.labels.service_name="${module.apis_service.service_name}" AND severity=ERROR AND jsonPayload.event="withholding_failed"' --project=${var.project_id} --freshness=1d --limit=20`. Each line gives `shown`, what went out in place of the answer, `error`, the class of the exception, and `at`, the function and line that raised it. `unruled` is set when the error is `UnruledField`: it names the model or field that `search.engine.withheld_fields.FIELDS` has no ruling for, and the fix is to add one there. Any other error is a fault in the code of `search.engine.withheld_figures` or of what it calls, and it repeats for each question that meets the same shape of answer until a fix is deployed.
    EOT
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "3600s"
  }
}

# Any one line opens the incident, and it closes after 10 minutes without one.
# Once the lines stop, the metric has a gap and no zeros, and auto_close cannot
# be shorter than 30 minutes, so the condition itself reads missing data as
# false. Cloud Monitoring allows that only with a duration of at least 60 s. The
# 600 s window keeps a single line true for longer than that, so the incident
# opens about a minute after the first line. Reads run only while searches
# arrive, so 10 minutes without a search also closes the incident, and the next
# failed read past the 2 minutes opens another.
resource "google_monitoring_alert_policy" "search_withdrawn_datasets_stale" {
  project      = var.project_id
  display_name = "Search cannot read which datasets are withdrawn"
  combiner     = "OR"

  depends_on = [time_sleep.search_withheld_metric_propagation]

  conditions {
    display_name = "withdrawn_datasets_stale logged"

    condition_threshold {
      filter                  = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.search_withdrawn_datasets_stale.name}\""
      comparison              = "COMPARISON_GT"
      threshold_value         = 0
      duration                = "60s"
      evaluation_missing_data = "EVALUATION_MISSING_DATA_INACTIVE"

      aggregations {
        alignment_period     = "600s"
        per_series_aligner   = "ALIGN_SUM"
        cross_series_reducer = "REDUCE_SUM"
        group_by_fields      = ["resource.label.service_name"]
      }
    }
  }

  documentation {
    mime_type = "text/markdown"
    content   = <<-EOT
      Search on ${module.apis_service.service_name} has failed for at least 2 minutes to read which datasets are withdrawn from the Datasets store. While `figures_shown` is `true`, an instance uses the last set it read, so a dataset withdrawn since then still shows its figures. When that set is 10 minutes old the lines give `figures_shown` as `false`, and the instance's search answers show no figures until a read succeeds.

      Read the cause: `gcloud logging read 'resource.type="cloud_run_revision" AND resource.labels.service_name="${module.apis_service.service_name}" AND (jsonPayload.event="withdrawn_datasets_stale" OR jsonPayload.message=~"^withdrawn_datasets_read_failed ")' --project=${var.project_id} --freshness=1h --limit=40`. The `withdrawn_datasets_read_failed` lines give the class of the error. A timeout or a connection error points at the Cloud SQL instance or the private path to it, and the Datasets routes of the same service then fail too. A pool timeout with the instance healthy points at too few connections.

      The incident closes 10 minutes after the last line. If a dataset was withdrawn while it was open, search for it once it closes and check that its figures are gone.
    EOT
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "1800s"
  }
}
