# Alerting on /v2 faults that search_alert.tf does not count. Each counts over
# an hour, since at a few questions a minute a full failure of one route gives
# only a handful of failures in five minutes.

locals {
  v2_log_alerts = {
    # A streamed answer that is refused for spend is an event inside a 200, so
    # the request log cannot show it. The search's own log line has the code
    # for streamed and plain answers alike. `spend_refused_by` says whose amount
    # refused it: `caller` is one caller at the part set for it, which needs
    # nothing and is not counted. `model_unavailable` counts the spend that
    # answers in progress have reserved and a spend that cannot be recorded.
    v2_model_spend_refused = {
      title     = "Questions on /v2 refused for model spend"
      condition = "3 or more questions refused in an hour"
      threshold = 2
      filter    = <<-EOT
        jsonPayload.message=~"^resolve .*(\"error_code\": \"model_unavailable\"|\"spend_refused_by\": \"share\")"
        NOT jsonPayload.message=~"\"spend_refused_by\": \"caller\""
      EOT
      doc       = <<-EOT
        ${module.apis_service.service_name} refuses new questions on `/v2` because the model spend that callers share is used up, or cannot be recorded. Stored answers, datasets, files and charts are still served. One caller at its own part of the spend does not count here.

        Read why: in Logs Explorer, filter on `jsonPayload.event="v2_request" jsonPayload.code=("allowance_exhausted" OR "model_unavailable")` and read `cause` and `tier`. `spend_share_spent` (429) means that the tier's share is spent until the hour or the UTC day ends. `spend_caller_spent` (429) is one caller at its own part, and needs nothing. `spend_in_flight` (503) means that answers in progress have reserved the rest, and passes in seconds. No cause means that the spend could not be recorded or priced. A streamed answer leaves no such line. Then add up `model_cost_micros` by `caller_key` on the `v2_request` lines of the last hour: a few callers with most of it are using up the share of everyone in their tier.

        `model_spend_ceiling_usd` in this stack sets the day's ceiling. Raising it costs money, so ask the owner first.
      EOT
    }
    # One line each time the spend of a shared amount passes 80% of it. An hour's line
    # is left out: the hour passes by itself, and its incident would hide the day's.
    v2_model_spend_nearly_spent = {
      title     = "Model spend on /v2 near its limit"
      condition = "A shared amount of the day's model spend is 80% used"
      threshold = 0
      filter    = <<-EOT
        jsonPayload.event="spend_share_nearly_spent"
        jsonPayload.window="day"
      EOT
      doc       = <<-EOT
        ${module.apis_service.service_name} has used 80% of a day's amount of model spend that `/v2` callers share. Questions are still answered. Once the amount is used up, new questions of its callers are refused until the UTC day ends.

        In Logs Explorer, filter on `jsonPayload.event="spend_share_nearly_spent" jsonPayload.window="day"` and read `share` (`anonymous` for callers who are not signed in, `other` for everyone else, `total` for the day's ceiling), `spent_micros` and `limit_micros`, in millionths of a dollar. Then add up `model_cost_micros` by `caller_key` on the `v2_request` lines of that day. A few callers with most of it are heavy use by those callers. Many callers with a little each are more visitors than the ceiling allows for.

        `model_spend_ceiling_usd` in this stack sets the day's ceiling. Raising it costs money, so ask the owner first.
      EOT
    }
    v2_failed_answers = {
      title     = "/v2 failing outside search"
      condition = "5 or more 5xx answers outside search in an hour"
      threshold = 4
      filter    = <<-EOT
        log_id("run.googleapis.com/requests")
        httpRequest.requestUrl=~"^(https?://[^/?#]+)?/(v2|v|internal/(components|datasets|graph|presentation))/"
        NOT httpRequest.requestUrl=~"^(https?://[^/?#]+)?/v2/search/resolve([?]|$)"
        httpRequest.status>=500
      EOT
      doc       = <<-EOT
        ${module.apis_service.service_name} answers 5xx on `/v2`, `/v` or the `/internal` routes that the website and the assistant call: datasets, files, components, the graph, or the deletion of an account (`/internal/components/delete-account`). Search has its own alert.

        In Logs Explorer, filter on `jsonPayload.event="v2_request" jsonPayload.status>=500` and read `route`, `code` and `cause`. A 503 on the JSON, Excel or Parquet file of a version means that `admin write-names` has not run for it. If most routes fail, look at the Cloud SQL instance and the service's own errors first.
      EOT
    }
    # The assistant and the website send these. A run of 400 or 401 means that
    # a token, a key or a setting is missing, and the reader sees no chart.
    v2_charts_refused = {
      title     = "Charts refused on /v2"
      condition = "5 or more charts refused with 400 or 401 in an hour"
      threshold = 4
      filter    = <<-EOT
        jsonPayload.event="v2_request"
        jsonPayload.route="/v2/components"
        jsonPayload.method="POST"
        (jsonPayload.status=400 OR jsonPayload.status=401)
      EOT
      doc       = <<-EOT
        ${module.apis_service.service_name} refuses new charts on `POST /v2/components`.

        In Logs Explorer, filter on `jsonPayload.event="v2_request" jsonPayload.route="/v2/components" jsonPayload.status>=400` and read `code`, `credential` and `caller_key`. 401 for many callers points at the visitor token keys (`token_verify_keys_version` here, `token_signing_key_version` in the website stack). 400 from one `caller_key` can be one outside client with a wrong request, which needs nothing.
      EOT
    }
  }
}

resource "google_logging_metric" "v2" {
  for_each = local.v2_log_alerts
  name     = "${var.namespace}-${replace(each.key, "_", "-")}"
  project  = var.project_id
  filter   = <<-EOT
    resource.type="cloud_run_revision"
    resource.labels.service_name="${module.apis_service.service_name}"
    resource.labels.location="${var.region}"
    ${indent(4, chomp(each.value.filter))}
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# Waits out the metrics' propagation to Cloud Monitoring, as in search_alert.tf.
resource "time_sleep" "v2_metric_propagation" {
  triggers = {
    metrics = join(",", [for metric in google_logging_metric.v2 : metric.name])
  }
  create_duration = "120s"
}

resource "google_monitoring_alert_policy" "v2" {
  for_each     = local.v2_log_alerts
  project      = var.project_id
  display_name = each.value.title
  combiner     = "OR"

  depends_on = [time_sleep.v2_metric_propagation]

  conditions {
    display_name = each.value.condition

    condition_threshold {
      filter          = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.v2[each.key].name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = each.value.threshold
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
    content   = each.value.doc
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "3600s"
  }
}

# The Job recovers lost tasks and unfinished takedowns every five minutes, and
# keeps the versions behind live shares. Several commands that people run on it
# exit 1 to report what they left, so a run by hand can open this too.
resource "google_monitoring_alert_policy" "datasets_maintenance_failed" {
  project      = var.project_id
  display_name = "Datasets maintenance failed"
  combiner     = "OR"

  conditions {
    display_name = "datasets maintenance Job execution failed"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND resource.labels.job_name=\"${google_cloud_run_v2_job.datasets_maintenance.name}\" AND resource.labels.location=\"${var.region}\" AND metric.type=\"run.googleapis.com/job/completed_execution_count\" AND metric.labels.result=\"failed\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "300s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  documentation {
    mime_type = "text/markdown"
    content   = <<-EOT
      An execution of ${google_cloud_run_v2_job.datasets_maintenance.name} failed. Open its latest failed execution and read its arguments and its last `ERROR` line. A run that a person started, such as `admin map-components`, exits 1 to report what it left, and is for that person to read. A scheduled run (`recover`, `reconcile-slot-holds`) that fails twice in a row needs a fix the same day: files stay pending, and versions behind live shares lose their hold.
    EOT
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "3600s"
  }
}
