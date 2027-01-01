project_id = "prod-fin-observatory"
region     = "europe-west1"
namespace  = "dfo-prod"

# Days the log bucket keeps raw Cloud Run entries, and so how far back
# `dfo_logs` reaches. A year lets a new analytics model back-fill, and limits
# how long raw IPs and user agents are kept.
log_retention_days = 365

# Made by hand in the Cloud Monitoring console (infra/dfo-prod/apis/README.md,
# "Alerts"). The plan fails until it exists.
alert_notification_channel = "one-data-platform-alerts"

# Numeric GitHub id of DevelopmentFinanceObservatory/analytics, which its CI and
# deploy Workload Identity bindings need.
analytics_repository_id = "1464310463"

# The analytics Deploy workflow moves the Jobs named in the repository variable
# ANALYTICS_JOBS to each later image.
analytics_jobs_enabled = true
analytics_jobs_image   = "europe-west1-docker.pkg.dev/prod-fin-observatory/analytics/dfo-analytics:e7371e5adc6dab5df7fab3be90a4ce354639b74b"

# A probe is switched on once its canary execution has written valid rows. The
# citation probe stays off.
analytics_dbt_schedule_enabled = true
analytics_probes_enabled = {
  repos              = true
  lighthouse         = true
  replay             = true
  "call-specs"       = true
  "topics-variables" = true
  "topics-turns"     = true
  "topics-specs"     = true
}
