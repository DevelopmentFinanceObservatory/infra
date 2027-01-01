# The caller writes X-DFO-Client, so the extractor's fixed list bounds the
# label, and any other name lands in one empty bucket.
# One library call can be many requests: polls, re-posts, retries and downloads
# all count. A browser's download has no such header and is missed. So are
# requests refused before the app logs them, so read failure rates from the
# run.googleapis.com/requests log.
resource "google_logging_metric" "client_calls" {
  name        = "${var.namespace}-client-calls"
  project     = var.project_id
  description = "HTTP requests to the ${module.apis_service.service_name} service that name a client in X-DFO-Client, by client and status."
  filter      = <<-EOT
    resource.type="cloud_run_revision"
    resource.labels.service_name="${module.apis_service.service_name}"
    resource.labels.location="${var.region}"
    jsonPayload.logger="dfo_platform.request"
    jsonPayload.client_name:*
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"

    labels {
      key         = "client"
      value_type  = "STRING"
      description = "The DFO client library from the X-DFO-Client header: dfo-python or dfo-ts. Empty for any other name."
    }

    labels {
      key         = "status"
      value_type  = "STRING"
      description = "The HTTP status code the service logged, such as 200 or 404. Empty when the request ended with no response. Group by class at query time."
    }
  }

  label_extractors = {
    client = "REGEXP_EXTRACT(jsonPayload.client_name, \"^(dfo-python|dfo-ts)$\")"
    status = "EXTRACT(jsonPayload.http_status)"
  }
}
