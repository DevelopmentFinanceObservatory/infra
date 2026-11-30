# The graph release: a job that reads the Data Commons Spanner database and
# publishes an immutable release of the platform tables and the DFO parts
# derived from them, after a gate. The apis service and the datasets worker
# load the published release. The job writes each release's parts and
# manifest create-only and moves one pointer last. It reuses variables.tf's
# Spanner ids and main.tf's google_project_service.cloudscheduler, follows
# origin_catalogue.tf's alerting conventions, and has its own identities and
# bucket.

variable "graph_release_serving" {
  description = "Whether the apis service and datasets worker load the graph release (GRAPH_RELEASE_URI). They refuse to start when no release is published, so set it true only once the builder has published in this environment."
  type        = bool
  default     = false
}

variable "graph_release_coverage" {
  description = "Whether the apis service, the datasets worker and the search catalogue job serve the code index and coverage from the graph release (GRAPH_RELEASE_COVERAGE=1). Requires graph_release_serving. The release must already carry its serving views, which the builder publishes whenever it runs."
  type        = bool
  default     = false

  validation {
    condition     = !var.graph_release_coverage || var.graph_release_serving
    error_message = "graph_release_coverage reads the release that graph_release_serving mounts, so it requires graph_release_serving."
  }
}

variable "graph_release_origin" {
  description = "Whether the apis service, the datasets worker and the search catalogue job read the origin catalogue from the graph release (GRAPH_RELEASE_ORIGIN=1) in place of the origin catalogue artifact. Requires graph_release_coverage, since dfo-apis refuses GRAPH_RELEASE_ORIGIN without GRAPH_RELEASE_COVERAGE at startup."
  type        = bool
  default     = false

  validation {
    condition     = !var.graph_release_origin || var.graph_release_coverage
    error_message = "graph_release_origin reads the release that graph_release_coverage binds, so it requires graph_release_coverage."
  }
}

variable "graph_release_enabled" {
  description = "Whether the graph release builder runs. False (the default) creates the Scheduler trigger paused and the alert policies disabled, so the stack applies before the dfo-apis image that carries graph_release.job is deployed. Set true once that image is live."
  type        = bool
  default     = false
}

# ─────────────────────────────────────────────────────────────────────────────
# Bucket
# ─────────────────────────────────────────────────────────────────────────────

# A dedicated bucket: the Datasets working bucket expires objects after 30
# days, which would delete the pointer in a quiet month, and GCS has no
# prefix-scoped IAM. It is separate from the origin catalogue bucket, so the
# builder's write access reaches only its own releases.
resource "google_storage_bucket" "graph_release" {
  name                        = "${var.namespace}-graph-release-${var.project_id}"
  project                     = var.project_id
  location                    = var.region
  uniform_bucket_level_access = true

  # No lifecycle_rule: the job prunes releases itself, and the pointer names
  # a manifest a bucket-level age rule could delete.
}

output "graph_release_bucket_name" {
  description = "Name of the graph release bucket. The job publishes parts and manifests and moves one pointer; dfo-apis's GRAPH_RELEASE_URI reads gs://<this>/."
  value       = google_storage_bucket.graph_release.name
}

# ─────────────────────────────────────────────────────────────────────────────
# Job identity and its Spanner, Cloud Run and storage access
# ─────────────────────────────────────────────────────────────────────────────

# Its own identity, so the grants below reach the builder alone.
resource "google_service_account" "graph_release_job" {
  project      = var.project_id
  account_id   = "${var.namespace}-graph-release-job"
  display_name = "Graph release build job"
}

# The job reads the Data Commons database directly with the Spanner client,
# which needs the database reader role. It reads through no BigQuery
# connection, so it holds no BigQuery role, no instance-level Spanner role
# and no Data Boost role.
resource "google_spanner_database_iam_member" "graph_release_job_spanner_reader" {
  instance = var.dc_spanner_instance_id
  database = var.dc_spanner_database_id
  role     = "roles/spanner.databaseReader"
  member   = google_service_account.graph_release_job.member
}

# The job reads the DC service's serving revision through the Cloud Run Admin
# API, as graph_generation_access.tf grants the serving identities, and
# stamps each release with it.
resource "google_cloud_run_v2_service_iam_member" "graph_release_job_dc_viewer" {
  project  = var.project_id
  location = var.region
  name     = var.datacommons_service_name
  role     = "roles/run.viewer"
  member   = google_service_account.graph_release_job.member
}

# The job creates parts and manifests, moves the pointer, takes and releases
# a create-only lease, and prunes old releases, so it needs create, get, list
# and delete: roles/storage.objectUser.
resource "google_storage_bucket_iam_member" "graph_release_job_object_user" {
  bucket = google_storage_bucket.graph_release.name
  role   = "roles/storage.objectUser"
  member = google_service_account.graph_release_job.member
}

# Read-only for the serving identities, which load the release.
resource "google_storage_bucket_iam_member" "graph_release_apis_runtime_viewer" {
  bucket = google_storage_bucket.graph_release.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${module.apis_service.runtime_service_account_email}"
}

resource "google_storage_bucket_iam_member" "graph_release_datasets_worker_viewer" {
  bucket = google_storage_bucket.graph_release.name
  role   = "roles/storage.objectViewer"
  member = google_service_account.datasets_worker.member
}

# The search catalogue job loads the release it builds the catalogue from,
# once var.graph_release_coverage is true.
resource "google_storage_bucket_iam_member" "graph_release_search_catalogue_viewer" {
  count = var.graph_release_coverage ? 1 : 0

  bucket = google_storage_bucket.graph_release.name
  role   = "roles/storage.objectViewer"
  member = google_service_account.search_catalogue_job.member
}

resource "google_service_account_iam_member" "graph_release_job_deployer_act_as" {
  service_account_id = google_service_account.graph_release_job.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${data.google_service_account.apis_deployer.email}"
}

# ─────────────────────────────────────────────────────────────────────────────
# Job
# ─────────────────────────────────────────────────────────────────────────────

variable "graph_release_bootstrap_image" {
  description = "Overrides the image both the scheduled and the candidate graph release Job are created with. The deploy pipeline replaces it per execution; null (the default) bootstraps from local.live_apis_image, the tag the apis service is currently running."
  type        = string
  default     = null
}

# The scheduled Job and the candidate Job below run one definition, held in
# this local, so the candidate builds exactly what the scheduled Job would on
# the image the deploy hands it. `lifecycle` and `depends_on` cannot come from
# a local, so each Job repeats them.
locals {
  graph_release_job = {
    # No retry. The Scheduler polls every 2 minutes and the job's lease
    # keeps overlapping executions from both building, so a retry only
    # delays the poll that would have started the next attempt.
    max_retries = 0

    # Equal to the lease ttl in dfo-apis's graph_release.job. A lease
    # lapses after that long because Cloud Run has killed the run holding
    # it by then, and the job has no renewal, so the two values move
    # together.
    timeout = "1800s"

    image   = coalesce(var.graph_release_bootstrap_image, local.live_apis_image)
    command = ["python"]
    args    = ["-m", "graph_release.job"]

    limits = {
      cpu    = "2"
      memory = "8Gi"
    }

    service_account = google_service_account.graph_release_job.email

    # The same private path the service and the migrate Job use; the mixer
    # sits on a public address, reached over the default route.
    vpc_network    = module.psc_network.network_id
    vpc_subnetwork = module.psc_network.subnetwork_id
    vpc_egress     = "PRIVATE_RANGES_ONLY"

    # The list order matches the scheduled Job's existing env order.
    # Reordering it plans an in-place update.
    env = [
      { name = "GRAPH_RELEASE_URI", value = "gs://${google_storage_bucket.graph_release.name}/" },
      { name = "GRAPH_RELEASE_SPANNER_PROJECT", value = var.project_id },
      { name = "GRAPH_RELEASE_SPANNER_INSTANCE", value = var.dc_spanner_instance_id },
      { name = "GRAPH_RELEASE_SPANNER_DATABASE", value = var.dc_spanner_database_id },
      { name = "DATACOMMONS_SERVICE_NAME", value = "projects/${var.project_id}/locations/${var.region}/services/${var.datacommons_service_name}" },
      # Our mixer and its SDMX API, which the gate reads. The dev graph
      # serves reads anonymously, so DATASETS_GRAPH_TOKEN stays unset, as on
      # the apis service.
      { name = "DATASETS_GRAPH_BASE_URL", value = var.datasets_graph_base_url },
      { name = "DATASETS_SDMX_BASE_URL", value = var.datasets_sdmx_base_url },
      # The builder starts one search catalogue execution after each
      # publish, through the Cloud Run Admin API. It does so whenever the
      # variable is set, whatever graph_release_coverage says: without the
      # flag the execution finds an unchanged build key and exits. Both Jobs
      # name the scheduled search catalogue Job, which writes the root the
      # serving image reads.
      { name = "SEARCH_CATALOGUE_JOB_NAME", value = "projects/${var.project_id}/locations/${var.region}/jobs/${google_cloud_run_v2_job.search_catalogue.name}" },
      { name = "SPANNER_DISABLE_BUILTIN_METRICS", value = "true" },
    ]
  }
}

resource "google_cloud_run_v2_job" "graph_release" {
  name     = "${var.namespace}-graph-release"
  location = var.region
  project  = var.project_id

  deletion_protection = var.stateless_deletion_protection

  template {
    template {
      service_account = local.graph_release_job.service_account
      max_retries     = local.graph_release_job.max_retries
      timeout         = local.graph_release_job.timeout

      containers {
        image   = local.graph_release_job.image
        command = local.graph_release_job.command
        args    = local.graph_release_job.args

        resources {
          limits = local.graph_release_job.limits
        }

        dynamic "env" {
          for_each = local.graph_release_job.env
          content {
            name  = env.value.name
            value = env.value.value
          }
        }
      }

      vpc_access {
        network_interfaces {
          network    = local.graph_release_job.vpc_network
          subnetwork = local.graph_release_job.vpc_subnetwork
        }
        egress = local.graph_release_job.vpc_egress
      }
    }
  }

  lifecycle {
    ignore_changes = [
      template[0].template[0].containers[0].image,
      client,
      client_version,
    ]
  }

  depends_on = [
    google_spanner_database_iam_member.graph_release_job_spanner_reader,
    google_storage_bucket_iam_member.graph_release_job_object_user,
  ]
}

resource "google_cloud_run_v2_job_iam_member" "graph_release_deployer_run_developer" {
  project  = google_cloud_run_v2_job.graph_release.project
  location = google_cloud_run_v2_job.graph_release.location
  name     = google_cloud_run_v2_job.graph_release.name
  role     = "roles/run.developer"
  member   = "serviceAccount:${data.google_service_account.apis_deployer.email}"
}

# run.jobs.run against the search catalogue job alone, for the call the
# builder makes after each publish.
resource "google_cloud_run_v2_job_iam_member" "graph_release_job_catalogue_invoker" {
  project  = google_cloud_run_v2_job.search_catalogue.project
  location = google_cloud_run_v2_job.search_catalogue.location
  name     = google_cloud_run_v2_job.search_catalogue.name
  role     = "roles/run.invoker"
  member   = google_service_account.graph_release_job.member
}

output "graph_release_job_name" {
  description = "Name of the scheduled graph release Job. The deploy workflow moves it to the new image with `gcloud run jobs update --image` after traffic moves, so its scheduled ticks publish the format the serving image reads."
  value       = google_cloud_run_v2_job.graph_release.name
}

# The candidate Job has no Scheduler trigger and no alerting. dfo-apis's
# deploy moves it to the new image and runs it (verify, build, verify) before
# traffic moves, so a release format change is built and checked on the image
# that will serve it while the scheduled Job stays on the serving image and
# keeps publishing the format the serving revisions read. The deploy moves the
# scheduled Job to the new image after the traffic move. It runs as the
# scheduled Job's service account, so it holds every grant above: the bucket,
# the Spanner database, the DC service and the search catalogue invoker. The
# alert filters below name the scheduled Job exactly, so a candidate
# execution neither alerts nor counts as a heartbeat.
resource "google_cloud_run_v2_job" "graph_release_candidate" {
  name     = "${var.namespace}-graph-release-candidate"
  location = var.region
  project  = var.project_id

  deletion_protection = var.stateless_deletion_protection

  template {
    template {
      service_account = local.graph_release_job.service_account
      max_retries     = local.graph_release_job.max_retries
      timeout         = local.graph_release_job.timeout

      containers {
        image   = local.graph_release_job.image
        command = local.graph_release_job.command
        args    = local.graph_release_job.args

        resources {
          limits = local.graph_release_job.limits
        }

        dynamic "env" {
          for_each = local.graph_release_job.env
          content {
            name  = env.value.name
            value = env.value.value
          }
        }
      }

      vpc_access {
        network_interfaces {
          network    = local.graph_release_job.vpc_network
          subnetwork = local.graph_release_job.vpc_subnetwork
        }
        egress = local.graph_release_job.vpc_egress
      }
    }
  }

  lifecycle {
    ignore_changes = [
      template[0].template[0].containers[0].image,
      client,
      client_version,
    ]
  }

  depends_on = [
    google_spanner_database_iam_member.graph_release_job_spanner_reader,
    google_storage_bucket_iam_member.graph_release_job_object_user,
  ]
}

resource "google_cloud_run_v2_job_iam_member" "graph_release_candidate_deployer_run_developer" {
  project  = google_cloud_run_v2_job.graph_release_candidate.project
  location = google_cloud_run_v2_job.graph_release_candidate.location
  name     = google_cloud_run_v2_job.graph_release_candidate.name
  role     = "roles/run.developer"
  member   = "serviceAccount:${data.google_service_account.apis_deployer.email}"
}

output "graph_release_candidate_job_name" {
  description = "Name of the unscheduled graph release candidate Job. The deploy workflow points it at the new image and runs a verify, a build and a verify execution against it before the datasets worker moves and before traffic moves."
  value       = google_cloud_run_v2_job.graph_release_candidate.name
}

# ─────────────────────────────────────────────────────────────────────────────
# Scheduler
# ─────────────────────────────────────────────────────────────────────────────

resource "google_service_account" "graph_release_scheduler" {
  project      = var.project_id
  account_id   = "${var.namespace}-graph-rel-scheduler"
  display_name = "Graph release job Cloud Scheduler trigger"
}

resource "google_cloud_run_v2_job_iam_member" "graph_release_scheduler_invoker" {
  project  = google_cloud_run_v2_job.graph_release.project
  location = google_cloud_run_v2_job.graph_release.location
  name     = google_cloud_run_v2_job.graph_release.name
  role     = "roles/run.invoker"
  member   = google_service_account.graph_release_scheduler.member
}

resource "google_cloud_scheduler_job" "graph_release" {
  name      = "${var.namespace}-graph-release-tick"
  project   = var.project_id
  region    = var.region
  schedule  = "*/2 * * * *"
  time_zone = "Etc/UTC"
  paused    = !var.graph_release_enabled

  http_target {
    http_method = "POST"
    uri         = "https://${var.region}-run.googleapis.com/apis/run.googleapis.com/v1/namespaces/${var.project_id}/jobs/${google_cloud_run_v2_job.graph_release.name}:run"

    oauth_token {
      service_account_email = google_service_account.graph_release_scheduler.email
      scope                 = "https://www.googleapis.com/auth/cloud-platform"
    }
  }

  depends_on = [
    google_project_service.cloudscheduler,
    google_cloud_run_v2_job_iam_member.graph_release_scheduler_invoker,
  ]
}

# ─────────────────────────────────────────────────────────────────────────────
# Alerting: a stale import, a failed gate, a dependency down, a catalogue trigger that failed, a failed execution, or no tick completing
# ─────────────────────────────────────────────────────────────────────────────

# dfo-apis's graph_release.job logs `graph_release_stale` while the newest
# import has waited over 30 minutes without a release, `graph_release_gate_failed`
# when the gate finds a deterministic fault and keeps the previous release
# serving, and `graph_release_unavailable` when a dependency (the mixer,
# SDMX, the bucket or the Admin API) could not answer. A gate finding and an
# unavailable dependency both exit 0, so these log metrics are their only
# alert. `graph_release_catalogue_trigger_failed` is logged at WARNING when
# the call that starts the search catalogue job after a publish fails. The
# job still reports the release as published and exits 0, so this metric is
# the only alert, and the catalogue stays on the previous release until the
# next publish or deploy starts the job. The job exits non-zero for an exception it does not classify, a task
# timeout or an out-of-memory kill, and the failed-execution condition below
# covers those. Ticks in the next 10 minutes with the same inputs skip without
# rebuilding, exit 0 and log the recorded `graph_release_unavailable` line again,
# marked as a backoff repeat. The first tick after that retries.
resource "google_logging_metric" "graph_release_stale" {
  name    = "${var.namespace}-graph-release-stale"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.graph_release.name}"
    resource.labels.location="${var.region}"
    jsonPayload.event="graph_release_stale"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

resource "google_logging_metric" "graph_release_gate_failed" {
  name    = "${var.namespace}-graph-release-gate-failed"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.graph_release.name}"
    resource.labels.location="${var.region}"
    jsonPayload.event="graph_release_gate_failed"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

resource "google_logging_metric" "graph_release_catalogue_trigger_failed" {
  name    = "${var.namespace}-graph-release-catalogue-trigger-failed"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.graph_release.name}"
    resource.labels.location="${var.region}"
    jsonPayload.event="graph_release_catalogue_trigger_failed"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

resource "google_logging_metric" "graph_release_unavailable" {
  name    = "${var.namespace}-graph-release-unavailable"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.graph_release.name}"
    resource.labels.location="${var.region}"
    jsonPayload.event="graph_release_unavailable"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# Every tick logs `graph_release_heartbeat`. A Scheduler that stops starting
# the job produces no stale line and no failed execution. Only the heartbeat's
# absence shows it. The metric counts every tick that exits by a path the job
# classifies: published, skipped, gate failed or dependency unavailable. It
# leaves out two outcomes. A tick that raises an exception it does not
# classify logs `error` and no stale, gate or unavailable line. A build killed
# by the task timeout or out of memory logs nothing and leaves its lease, and
# every tick the lease blocks logs `lease_held`. Counting either would keep
# the heartbeat present while no build completes. The absence alert below
# covers a Scheduler that stopped and a build killed on every run. An absence
# condition arms only after its series has existed, so a builder that has
# never logged a heartbeat is covered by the failed-execution condition on
# the stale policy, which needs no earlier sample.
resource "google_logging_metric" "graph_release_heartbeat" {
  name    = "${var.namespace}-graph-release-heartbeat"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.graph_release.name}"
    resource.labels.location="${var.region}"
    jsonPayload.event="graph_release_heartbeat"
    NOT jsonPayload.outcome="error"
    NOT jsonPayload.outcome="lease_held"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# `graph_release_published` carries `blind_spots.shared` and
# `blind_spots.unread`, counts of variables outside the release in its own
# families. The release still publishes with a nonzero count, so this metric
# counts the publishes that carry one and is that case's only alert.
resource "google_logging_metric" "graph_release_blind_spots" {
  name    = "${var.namespace}-graph-release-blind-spots"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.graph_release.name}"
    resource.labels.location="${var.region}"
    jsonPayload.event="graph_release_published"
    (jsonPayload.blind_spots.shared>0 OR jsonPayload.blind_spots.unread>0)
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# The apis service and the datasets worker load the release in process. Each
# logs `graph_release_refused` at ERROR, once per release id, when it declines
# a release it cannot serve and keeps the one it holds, and
# `graph_release_recheck_failed` at WARNING on every recheck of the pointer
# that fails or is skipped, about once a minute per instance while it fails.
# Neither stops the service, so these log metrics are their only alert.
locals {
  graph_release_serving_services = [
    module.apis_service.service_name,
    local.datasets_worker_service_name,
  ]
  graph_release_serving_filter = <<-EOT
    resource.type="cloud_run_revision"
    resource.labels.service_name=(${join(" OR ", [for name in local.graph_release_serving_services : "\"${name}\""])})
    resource.labels.location="${var.region}"
  EOT
}

resource "google_logging_metric" "graph_release_refused" {
  name    = "${var.namespace}-graph-release-refused"
  project = var.project_id
  filter  = <<-EOT
    ${local.graph_release_serving_filter}
    jsonPayload.event="graph_release_refused"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

resource "google_logging_metric" "graph_release_recheck_failed" {
  name    = "${var.namespace}-graph-release-recheck-failed"
  project = var.project_id
  filter  = <<-EOT
    ${local.graph_release_serving_filter}
    jsonPayload.event="graph_release_recheck_failed"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# Waits out the log-based metrics' propagation to Cloud Monitoring before
# the alert policies name them. The Terraform google provider's create call
# for google_logging_metric returns as soon as the API accepts the metric
# definition, but Cloud Monitoring's own descriptor for a brand-new log-based
# metric can take up to a few minutes to propagate to the alerting backend;
# creating an alert policy immediately afterward risks a 404 "Cannot find
# metric(s) that match type" that a plain depends_on can't close, since that
# only orders the two API calls, not the metric's propagation between them.
# condition_threshold has no disable_metric_validation escape hatch (that
# argument exists only on condition_prometheus_query_language in the current
# provider), so this waits out the propagation window explicitly instead.
resource "time_sleep" "graph_release_metric_propagation" {
  depends_on = [
    google_logging_metric.graph_release_stale,
    google_logging_metric.graph_release_gate_failed,
    google_logging_metric.graph_release_unavailable,
    google_logging_metric.graph_release_catalogue_trigger_failed,
    google_logging_metric.graph_release_heartbeat,
    google_logging_metric.graph_release_refused,
    google_logging_metric.graph_release_recheck_failed,
    google_logging_metric.graph_release_blind_spots,
  ]
  # A new metric replaces the sleep, so the policies wait for it as they did
  # for the first ones. depends_on alone leaves an existing sleep in place.
  triggers = {
    metrics = join(",", [
      google_logging_metric.graph_release_stale.name,
      google_logging_metric.graph_release_gate_failed.name,
      google_logging_metric.graph_release_unavailable.name,
      google_logging_metric.graph_release_catalogue_trigger_failed.name,
      google_logging_metric.graph_release_heartbeat.name,
      google_logging_metric.graph_release_refused.name,
      google_logging_metric.graph_release_recheck_failed.name,
      google_logging_metric.graph_release_blind_spots.name,
    ])
  }
  create_duration = "120s"
}

resource "google_monitoring_alert_policy" "graph_release_stale" {
  project      = var.project_id
  display_name = "Graph release stale, gate failed, dependency unavailable, catalogue trigger failed or execution failed"
  combiner     = "OR"
  enabled      = var.graph_release_enabled

  depends_on = [time_sleep.graph_release_metric_propagation]

  # ALIGN_SUM, since Cloud Logging writes a zero sample in the interval
  # beside each non-zero one, which ALIGN_COUNT would count as an event.
  conditions {
    display_name = "graph_release_stale logged"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.graph_release_stale.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "120s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  conditions {
    display_name = "graph_release_gate_failed logged"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.graph_release_gate_failed.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "120s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  # A dependency that is down for one tick is retried on the next, so this
  # condition fires only when it has answered nothing for 15 minutes. The ticks
  # that back off for 600 s after an unavailable result log the line again, and
  # so do the ticks that find the retry build holding the lease, so it recurs
  # every 2-minute tick for as long as the outage lasts.
  conditions {
    display_name = "graph_release_unavailable logged for 15 minutes"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.graph_release_unavailable.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "900s"

      aggregations {
        alignment_period   = "120s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  conditions {
    display_name = "graph_release_catalogue_trigger_failed logged"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.graph_release_catalogue_trigger_failed.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "120s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  # The job exits non-zero only for an unclassified exception, a task timeout
  # or an out-of-memory kill. It sits in this policy, not the heartbeat one,
  # because a failed execution is a discrete event and the 7-day auto-close
  # there would keep its incident open for a week after the job recovers. The
  # 120s period matches the 2-minute schedule.
  conditions {
    display_name = "graph release Job execution failed"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND resource.labels.job_name=\"${google_cloud_run_v2_job.graph_release.name}\" AND resource.labels.location=\"${var.region}\" AND metric.type=\"run.googleapis.com/job/completed_execution_count\" AND metric.labels.result=\"failed\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "120s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "3600s"
  }
}

# Its own policy, so its incident closes on its own timer. The conditions
# above auto-close after an hour, which would close an absence incident
# while the heartbeat is missing. 2100 seconds exceeds the 1800-second task
# timeout plus one 2-minute tick, so a healthy build, which logs its own
# heartbeat when it finishes, lands it inside the window. A build killed at the
# timeout logs none, and the `lease_held` ticks after it are not counted, so
# the alert opens once the window passes.
resource "google_monitoring_alert_policy" "graph_release_heartbeat" {
  project      = var.project_id
  display_name = "Graph release job not running"
  combiner     = "OR"
  enabled      = var.graph_release_enabled

  depends_on = [time_sleep.graph_release_metric_propagation]

  conditions {
    display_name = "no graph_release_heartbeat for 2100s"

    condition_absent {
      filter   = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.graph_release_heartbeat.name}\""
      duration = "2100s"

      aggregations {
        alignment_period   = "120s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "604800s"
  }
}

# One policy for the two serving events. A refusal is a discrete event that
# logs once per release id, so any occurrence opens an incident. A recheck
# failure is logged about once a minute per instance while it lasts, so the
# condition needs it present in every 2-minute window for 10 minutes before it
# opens; a single failed read of the pointer does not. Each revision of the
# apis service and the worker is its own series, so either service tripping
# either condition opens the incident.
resource "google_monitoring_alert_policy" "graph_release_serving" {
  project      = var.project_id
  display_name = "Graph release refused or pointer recheck failing on the apis service or datasets worker"
  combiner     = "OR"
  enabled      = var.graph_release_enabled

  depends_on = [time_sleep.graph_release_metric_propagation]

  conditions {
    display_name = "graph_release_refused logged"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.graph_release_refused.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "120s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  conditions {
    display_name = "graph_release_recheck_failed logged for 10 minutes"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.graph_release_recheck_failed.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "600s"

      aggregations {
        alignment_period   = "120s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "3600s"
  }
}

# A swap holds the serving release and the incoming one in memory together, so
# an instance near its limit is an instance the next swap can kill. Cloud Run
# reports memory utilisation as a distribution of per-instance fractions; the
# p99 over 5 minutes above 0.8 catches one instance running hot. The policy
# names both services, since the same release loads in each.
resource "google_monitoring_alert_policy" "graph_release_memory" {
  project      = var.project_id
  display_name = "Apis service or datasets worker memory above 80%"
  combiner     = "OR"
  enabled      = var.graph_release_enabled

  dynamic "conditions" {
    for_each = local.graph_release_serving_services

    content {
      display_name = "${conditions.value} memory p99 above 80%"

      condition_threshold {
        filter          = "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${conditions.value}\" AND metric.type=\"run.googleapis.com/container/memory/utilizations\""
        comparison      = "COMPARISON_GT"
        threshold_value = 0.8
        duration        = "0s"

        aggregations {
          alignment_period   = "300s"
          per_series_aligner = "ALIGN_PERCENTILE_99"
        }
      }
    }
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "3600s"
  }
}

# A notice, not a fault: the release published and serves. Its own policy, so
# the documentation below reaches the operator alone and its incident closes
# on its own timer.
resource "google_monitoring_alert_policy" "graph_release_blind_spots" {
  project      = var.project_id
  display_name = "Graph release published with blind spots"
  combiner     = "OR"
  enabled      = var.graph_release_enabled

  depends_on = [time_sleep.graph_release_metric_propagation]

  conditions {
    display_name = "graph_release_published with blind spots logged"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.graph_release_blind_spots.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "120s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  documentation {
    mime_type = "text/markdown"
    content   = "A release published with variables outside it in its own families: serving may miss members if the origin catalogue does not list them. See deploy/graph-release.md step 6 in dfo-apis."
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "3600s"
  }
}
