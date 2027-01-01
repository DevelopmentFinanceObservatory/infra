# The analytics repository's scheduled Cloud Run Jobs, their Cloud Scheduler
# triggers and their alerts. All run one image, and each Job's args pick the
# command, since the image has no entrypoint. `analytics_jobs_enabled` creates
# everything here. README "Analytics jobs" gives the order to switch it on.

variable "analytics_jobs_enabled" {
  description = "Creates the analytics Jobs, their Scheduler triggers and alerts, and the grants only a running Job needs (the edge logs bucket, the origin catalogue bucket, the secrets, the replay and topics specs Jobs' invoker grants on the apis service, the deployer's). Needs analytics_jobs_image."
  type        = bool
  default     = false
}

# Only a Job being created takes this image. After that the analytics
# repository's deploy moves it, and `lifecycle.ignore_changes` keeps that from
# reading as drift.
variable "analytics_jobs_image" {
  description = "Image the analytics Jobs are created with, a sha-tagged image of the analytics Artifact Registry repository, such as europe-west1-docker.pkg.dev/prod-fin-observatory/analytics/dfo-analytics:<sha>. Required when analytics_jobs_enabled is true."
  type        = string
  default     = null

  validation {
    condition     = !var.analytics_jobs_enabled || var.analytics_jobs_image != null
    error_message = "analytics_jobs_enabled needs analytics_jobs_image, an image the analytics Deploy workflow pushed."
  }
}

# The freshness Job checks the sources that the scheduled build reads, so it
# runs only beside it. The dbt Job itself needs `analytics_jobs_enabled` alone.
variable "analytics_dbt_schedule_enabled" {
  description = "Creates the dbt Job's 4-hourly trigger and its alert, and the source freshness Job with its trigger and alert. Needs analytics_jobs_enabled."
  type        = bool
  default     = false

  validation {
    condition     = !var.analytics_dbt_schedule_enabled || var.analytics_jobs_enabled
    error_message = "analytics_dbt_schedule_enabled needs analytics_jobs_enabled."
  }
}

# A probe's Job, account, secrets and tables exist whatever this says, so a
# canary execution can run before the trigger does (README "Analytics jobs").
variable "analytics_probes_enabled" {
  description = "Creates a probe's Cloud Scheduler trigger and its not-succeeding alert, by probe name (repos, lighthouse, replay, citations, topics-variables, topics-turns, topics-specs, call-specs). A probe missing from the map, or false, keeps its Job and has no trigger and no absence alert. Needs analytics_jobs_enabled. Switch a probe on after its canary execution has written valid rows."
  type        = map(bool)
  default = {
    repos      = false
    lighthouse = false
    replay     = false
    citations  = false

    "topics-variables" = false
    "topics-turns"     = false
    "topics-specs"     = false

    "call-specs" = false
  }

  validation {
    condition     = length(setsubtract(keys(var.analytics_probes_enabled), ["repos", "lighthouse", "replay", "citations", "topics-variables", "topics-turns", "topics-specs", "call-specs"])) == 0
    error_message = "analytics_probes_enabled keys must be probe names: repos, lighthouse, replay, citations, topics-variables, topics-turns, topics-specs, call-specs."
  }

  validation {
    condition     = !anytrue(values(var.analytics_probes_enabled)) || var.analytics_jobs_enabled
    error_message = "analytics_probes_enabled needs analytics_jobs_enabled."
  }
}

variable "analytics_grade_decision_backend" {
  description = "The decision model the grade Job asks, set as GRADE_DECISION_BACKEND: jev (TypeSafe) or gemini. The Job mounts only that backend's key, from analytics_grade_backend_keys, so a backend's secret needs a version only while it is selected. The exception is the TypeSafe key: the topics Jobs read it too, so it needs a live version whatever backend is selected."
  type        = string
  default     = "jev"

  validation {
    condition     = contains(["jev", "gemini"], var.analytics_grade_decision_backend)
    error_message = "analytics_grade_decision_backend must be jev or gemini."
  }
}

locals {
  analytics_grade_backend_keys = {
    jev    = { variable = "TYPESAFE_API_KEY", secret = google_secret_manager_secret.analytics_grader_typesafe.secret_id }
    gemini = { variable = "GOOGLE_API_KEY", secret = google_secret_manager_secret.analytics_grader_gemini.secret_id }
  }
  analytics_grade_backend_key = local.analytics_grade_backend_keys[var.analytics_grade_decision_backend]
}

locals {
  analytics_jobs_count = var.analytics_jobs_enabled ? 1 : 0

  # The hours each absence alert looks back: a week plus a day, a month plus
  # four days, or a day plus two hours. The interval is the shortest that Cloud
  # Monitoring allows for a PromQL condition over that window: 1 hour from 8 to
  # 16 days, 6 hours from 32 to 93 days
  # (docs.cloud.google.com/monitoring/alerts/using-promql).
  analytics_probes = {
    repos      = { lookback_hours = 192, evaluation_interval = "3600s" }
    lighthouse = { lookback_hours = 192, evaluation_interval = "3600s" }
    replay     = { lookback_hours = 192, evaluation_interval = "3600s" }
    citations  = { lookback_hours = 840, evaluation_interval = "21600s" }

    "topics-variables" = { lookback_hours = 192, evaluation_interval = "3600s" }
    "topics-turns"     = { lookback_hours = 26, evaluation_interval = "300s" }
    "topics-specs"     = { lookback_hours = 26, evaluation_interval = "300s" }
  }

  # The hourly call-specs Job has a switch like a probe but alerts through
  # `analytics_job_not_succeeding`, so it has no entry in `analytics_probes`.
  analytics_probe_switches = concat(keys(local.analytics_probes), ["call-specs"])

  analytics_probes_active = [for name in local.analytics_probe_switches : name if lookup(var.analytics_probes_enabled, name, false)]

  # Created by edge_logs.tf. The bucket must exist before the flag is switched
  # on.
  analytics_edge_logs_bucket = "${var.namespace}-edge-logs-${var.project_id}"

  # Created by the apis stack (origin_catalogue.tf).
  analytics_origin_catalogue_bucket = "${var.namespace}-origin-catalogue-${var.project_id}"

  # Copied from the ai stack's `langfuse_base_url` and
  # `langfuse_tracing_environment` (infra/stacks/ai/main.tf). The grader posts
  # its scores to the same Langfuse project.
  analytics_langfuse_base_url    = "https://cloud.langfuse.com"
  analytics_langfuse_environment = "${var.namespace}-ai"

  # The grader's lease lapses after this many minutes, and the task timeout may
  # be at most that, so the Job's timeout derives from it.
  analytics_grade_run_timeout_minutes = 60

  # The deterministic Cloud Run URL, which is also the audience of the ID token
  # the Jobs send. The name follows the apis stack's "${var.namespace}-apis".
  analytics_apis_service_name = "${var.namespace}-apis"
  analytics_apis_url          = "https://${local.analytics_apis_service_name}-${data.google_project.this.number}.${var.region}.run.app"

  analytics_topics_env = {
    TOPICS_BQ_PROJECT  = var.project_id
    TOPICS_DATASET     = google_bigquery_dataset.analytics_job["topics"].dataset_id
    TOPICS_CONCURRENCY = "10"
    TOPICS_MAX_ITEMS   = "50000"

    TOPICS_RUN_DEADLINE_MINUTES = "50"
  }

  # The site's launch day, where the GA4 user ranges start.
  ga4_user_ranges_floor = "2026-10-05"

  # Every Job has `max_retries = 0`, so the next scheduled run is the retry.
  # Each timeout keeps one execution from overlapping the next trigger.
  analytics_jobs = {
    dbt = {
      account = google_service_account.analytics["runner"]
      args    = ["dbt", "build", "--target", "prod"]
      # Above dbt's per-query timeout of 1800 s (the analytics repository's
      # dbt/profiles.yml).
      timeout  = "2700s"
      memory   = "1Gi"
      schedule = "25 */4 * * *"
      env      = {}
      secrets  = {}
    }
    edge = {
      account = google_service_account.analytics_job["edge"]
      args    = ["python", "-m", "dfo_analytics.extract.edge"]
      timeout = "2700s"
      # An object at the extract's 256 MiB decompressed cap peaks near 1.3 GiB.
      memory = "2Gi"
      # Before dbt's minute 25, so the build reads that hour's load.
      schedule = "5 * * * *"
      env = {
        EDGE_LOGS_BUCKET    = local.analytics_edge_logs_bucket
        EXPORT_BQ_PROJECT   = var.project_id
        EDGE_EXPORT_DATASET = google_bigquery_dataset.analytics_job["edge_export"].dataset_id
      }
      secrets = {
        CALLER_HMAC_KEY = "${var.namespace}-caller-hmac-key"
      }
    }
    grade = {
      account  = google_service_account.analytics_job["grader"]
      args     = ["python", "-m", "dfo_analytics.grade"]
      timeout  = "${local.analytics_grade_run_timeout_minutes * 60}s"
      memory   = "1Gi"
      schedule = "30 4 * * *"
      env = {
        GRADE_BQ_PROJECT            = var.project_id
        GRADE_SOURCE_DATASET        = "langfuse_export"
        GRADE_DATASET               = google_bigquery_dataset.analytics_job["studio_grades"].dataset_id
        GRADE_RUN_TIMEOUT_MINUTES   = tostring(local.analytics_grade_run_timeout_minutes)
        GRADE_DECISION_BACKEND      = var.analytics_grade_decision_backend
        LANGFUSE_BASE_URL           = local.analytics_langfuse_base_url
        LANGFUSE_EXPORT_ENVIRONMENT = local.analytics_langfuse_environment
      }
      secrets = {
        LANGFUSE_PUBLIC_KEY                          = "${var.namespace}-langfuse-public-key"
        LANGFUSE_SECRET_KEY                          = "${var.namespace}-langfuse-secret-key"
        (local.analytics_grade_backend_key.variable) = local.analytics_grade_backend_key.secret
      }
    }
    # Fails when a source's newest row is older than the error threshold in the
    # analytics repository's dbt/models/sources.yml. Runs as the dbt account,
    # which reads every source.
    freshness = {
      account  = google_service_account.analytics["runner"]
      args     = ["dbt", "source", "freshness", "--target", "prod", "--project-dir", "dbt", "--profiles-dir", "dbt"]
      timeout  = "900s"
      memory   = "1Gi"
      schedule = "50 */4 * * *"
      env      = {}
      secrets  = {}
    }
    repos = {
      account  = google_service_account.analytics_job["repos"]
      args     = ["python", "-m", "dfo_analytics.repos"]
      timeout  = "3600s"
      memory   = "1Gi"
      schedule = "0 4 * * 1"
      env = {
        REPO_SEARCH_BQ_PROJECT = var.project_id
        REPO_SEARCH_DATASET    = google_bigquery_dataset.analytics_job["repo_search"].dataset_id
      }
      secrets = {
        GITHUB_TOKEN = google_secret_manager_secret.analytics_probe["repos_github_token"].secret_id
      }
    }
    # Worst case: 15 measurements x (3 calls x 180 s + 30 s of backoff) = 8,550
    # s.
    lighthouse = {
      account  = google_service_account.analytics_job["lighthouse"]
      args     = ["python", "-m", "dfo_analytics.lighthouse"]
      timeout  = "10800s"
      memory   = "1Gi"
      schedule = "0 5 * * 1"
      env = {
        LIGHTHOUSE_BQ_PROJECT = var.project_id
        LIGHTHOUSE_DATASET    = google_bigquery_dataset.analytics_job["lighthouse"].dataset_id
      }
      secrets = {
        PSI_API_KEY = google_secret_manager_secret.analytics_probe["lighthouse_psi_api_key"].secret_id
      }
    }
    # `VERIFY_PRINCIPAL` opens the share sample and the analysis verify routes
    # alone. `EXPORT_ID_HMAC_KEY` is the website's event export key, so the
    # Job's `share_digest` equals the export's digest of the same `shareId`.
    replay = {
      account  = google_service_account.analytics_job["replay"]
      args     = ["python", "-m", "dfo_analytics.replay"]
      timeout  = "3600s"
      memory   = "1Gi"
      schedule = "0 6 * * 1"
      env = {
        REPLAY_BQ_PROJECT        = var.project_id
        REPLAY_DATASET           = google_bigquery_dataset.analytics_job["replay_probe"].dataset_id
        REPLAY_APIS_BASE_URL     = local.analytics_apis_url
        REPLAY_ID_TOKEN_AUDIENCE = local.analytics_apis_url
      }
      secrets = {
        VERIFY_PRINCIPAL   = "${var.namespace}-verify-principal"
        EXPORT_ID_HMAC_KEY = "${var.namespace}-website-export-hmac-key"
      }
    }
    # Each of three parallel providers asks 60 times in sequence, capped at 20
    # minutes an ask. The timeout ends only a pathological month.
    citations = {
      account  = google_service_account.analytics_job["citations"]
      args     = ["python", "-m", "dfo_analytics.citations"]
      timeout  = "86400s"
      memory   = "1Gi"
      schedule = "0 6 1 * *"
      env = {
        CITATION_PROBE_BQ_PROJECT = var.project_id
        CITATION_PROBE_DATASET    = google_bigquery_dataset.analytics_job["citation_probe"].dataset_id
      }
      secrets = {
        OPENAI_API_KEY = google_secret_manager_secret.analytics_probe["citations_openai_api_key"].secret_id
        GEMINI_API_KEY = google_secret_manager_secret.analytics_probe["citations_gemini_api_key"].secret_id
      }
    }
    # At 06:00 UTC yesterday has been over for six hours in the property's time
    # zone (Etc/GMT).
    "ga4-user-ranges" = {
      account  = google_service_account.analytics_job["ga4-ranges"]
      args     = ["python", "-m", "dfo_analytics.extract.ga4_user_ranges"]
      timeout  = "900s"
      memory   = "1Gi"
      schedule = "0 6 * * *"
      env = {
        GA4_USER_RANGES_GA4_PROPERTY = trimprefix(var.ga4_export_dataset, "analytics_")
        GA4_USER_RANGES_PROJECT      = var.project_id
        GA4_USER_RANGES_LOCATION     = local.bigquery_location
        GA4_USER_RANGES_FLOOR        = local.ga4_user_ranges_floor
      }
      secrets = {}
    }
  }

  analytics_jobs_topics = {
    # One Job per pass, so that each has its own account and schedule, and an
    # alert names the pass. Each run stops starting chunks at
    # `TOPICS_RUN_DEADLINE_MINUTES` and exits 0, inside the task timeout. The
    # variables and turns passes and the grader share the TypeSafe key, so their
    # times do not overlap: the grader at 04:30 and turns at 05:45 daily, and
    # variables on Mondays at 07:00, each with a 60-minute timeout. Specs calls
    # no model. Each variables request takes about 2,000 input tokens, so its
    # items are capped at 20,000.
    "topics-variables" = {
      account  = google_service_account.analytics_job["topic-vars"]
      args     = ["python", "-m", "dfo_analytics.topics", "variables"]
      timeout  = "3600s"
      memory   = "2Gi"
      schedule = "0 7 * * 1"
      env = merge(local.analytics_topics_env, {
        TOPICS_CATALOGUE_BUCKET = local.analytics_origin_catalogue_bucket
        TOPICS_MAX_ITEMS        = "20000"
      })
      secrets = {
        TYPESAFE_API_KEY = google_secret_manager_secret.analytics_grader_typesafe.secret_id
      }
    }
    # After the grader at 04:30, over the turns it has read.
    "topics-turns" = {
      account  = google_service_account.analytics_job["topic-turns"]
      args     = ["python", "-m", "dfo_analytics.topics", "turns"]
      timeout  = "3600s"
      memory   = "2Gi"
      schedule = "45 5 * * *"
      env = merge(local.analytics_topics_env, {
        TOPICS_SOURCE_DATASET       = "langfuse_export"
        TOPICS_TURN_LOOKBACK_DAYS   = "365"
        LANGFUSE_BASE_URL           = local.analytics_langfuse_base_url
        LANGFUSE_EXPORT_ENVIRONMENT = local.analytics_langfuse_environment
      })
      secrets = {
        TYPESAFE_API_KEY    = google_secret_manager_secret.analytics_grader_typesafe.secret_id
        LANGFUSE_PUBLIC_KEY = "${var.namespace}-langfuse-public-key"
        LANGFUSE_SECRET_KEY = "${var.namespace}-langfuse-secret-key"
      }
    }
    # The records credential admits only the members and exact version inputs
    # reads.
    "topics-specs" = {
      account  = google_service_account.analytics_job["topic-specs"]
      args     = ["python", "-m", "dfo_analytics.topics", "specs"]
      timeout  = "3600s"
      memory   = "2Gi"
      schedule = "0 8 * * *"
      env = merge(local.analytics_topics_env, {
        TOPICS_SPEC_SERVICES     = "${local.analytics_apis_service_name},${var.namespace}-website"
        TOPICS_APIS_URL          = local.analytics_apis_url
        TOPICS_APIS_AUDIENCE     = local.analytics_apis_url
        TOPICS_ANALYTICS_DATASET = google_bigquery_dataset.analytics["analytics"].dataset_id
        TOPICS_CONCURRENCY       = "1"
      })
      secrets = {
        TOPICS_RECORDS_PRINCIPAL = "${var.namespace}-records-principal"
      }
    }
  }

  # Runs after the hourly export (minute 0, 1,800 s timeout), so that the next
  # dbt build at minute 25 reads the run. The Job shares the Langfuse key with
  # the export, the grader and the topics turns pass, and its times keep them
  # apart. The 20-minute timeout ends a run by minute 55, before the export, and
  # the schedule skips 04:00 to 06:59, when the grader (04:30) and the turns
  # pass (05:45) run with 60-minute timeouts.
  analytics_jobs_call_specs = {
    "call-specs" = {
      account  = google_service_account.analytics_job["call-specs"]
      args     = ["python", "-m", "dfo_analytics.extract.observation_specs"]
      timeout  = "1200s"
      memory   = "1Gi"
      schedule = "35 0-3,7-23 * * *"
      env = {
        SPECS_BQ_PROJECT            = var.project_id
        SPECS_SOURCE_DATASET        = "langfuse_export"
        SPECS_DATASET               = google_bigquery_dataset.analytics_job["langfuse_specs"].dataset_id
        LANGFUSE_BASE_URL           = local.analytics_langfuse_base_url
        LANGFUSE_EXPORT_ENVIRONMENT = local.analytics_langfuse_environment
      }
      secrets = {
        LANGFUSE_PUBLIC_KEY = "${var.namespace}-langfuse-public-key"
        LANGFUSE_SECRET_KEY = "${var.namespace}-langfuse-secret-key"
      }
    }
  }

  analytics_jobs_created = {
    for name, job in merge(local.analytics_jobs, local.analytics_jobs_topics, local.analytics_jobs_call_specs) : name => job
    if var.analytics_jobs_enabled && (name != "freshness" || var.analytics_dbt_schedule_enabled)
  }

  analytics_job_secret_grants = merge([
    for name, job in local.analytics_jobs_created : {
      for env_name, secret in job.secrets : "${name} ${env_name}" => { job = name, secret = secret }
    }
  ]...)

  analytics_job_triggers = {
    for name, job in local.analytics_jobs_created : name => job
    if(name != "dbt" || var.analytics_dbt_schedule_enabled) && (!contains(local.analytics_probe_switches, name) || contains(local.analytics_probes_active, name))
  }
}

# The apis and ai stacks use both APIs too. Declaring them here keeps this
# stack's applies independent, and `disable_on_destroy = false` leaves them on
# for the other stacks.
resource "google_project_service" "analytics_jobs" {
  for_each = var.analytics_jobs_enabled ? toset(["run.googleapis.com", "cloudscheduler.googleapis.com"]) : toset([])

  service            = each.key
  disable_on_destroy = false
}

resource "google_storage_bucket_iam_member" "analytics_edge_logs_reader" {
  count = local.analytics_jobs_count

  bucket = local.analytics_edge_logs_bucket
  role   = "roles/storage.objectViewer"
  member = google_service_account.analytics_job["edge"].member
}

resource "google_storage_bucket_iam_member" "analytics_origin_catalogue_reader" {
  count = contains(keys(local.analytics_jobs_created), "topics-variables") ? 1 : 0

  bucket = local.analytics_origin_catalogue_bucket
  role   = "roles/storage.objectViewer"
  member = google_service_account.analytics_job["topic-vars"].member
}

# The caller HMAC key and the verify principal belong to the apis stack, which
# applies before this one, and the export ID key to the website stack, which
# creates it where `event_export_enabled` is on. The Langfuse keys are made by
# hand. The edge extract mounts the same caller key as the website and dfo-apis,
# so one client has one caller id in all three.
resource "google_secret_manager_secret_iam_member" "analytics_job_secret_accessor" {
  for_each = local.analytics_job_secret_grants

  project   = var.project_id
  secret_id = each.value.secret
  role      = "roles/secretmanager.secretAccessor"
  member    = local.analytics_jobs_created[each.value.job].account.member
}

# Prod's apis service admits only callers with roles/run.invoker. The grant is
# here because the apis stack applies first and cannot name this account.
resource "google_cloud_run_v2_service_iam_member" "analytics_replay_apis_invoker" {
  count = contains(keys(local.analytics_jobs_created), "replay") ? 1 : 0

  project  = var.project_id
  location = var.region
  name     = local.analytics_apis_service_name
  role     = "roles/run.invoker"
  member   = google_service_account.analytics_job["replay"].member
}

resource "google_cloud_run_v2_service_iam_member" "analytics_topics_apis_invoker" {
  count = contains(keys(local.analytics_jobs_created), "topics-specs") ? 1 : 0

  project  = var.project_id
  location = var.region
  name     = local.analytics_apis_service_name
  role     = "roles/run.invoker"
  member   = google_service_account.analytics_job["topic-specs"].member
}

resource "google_cloud_run_v2_job" "analytics" {
  for_each = local.analytics_jobs_created

  name     = "${var.namespace}-analytics-${each.key}"
  location = var.region
  project  = var.project_id

  # The Jobs have no state, so switching the flag off may delete them.
  deletion_protection = false

  template {
    template {
      service_account = each.value.account.email
      max_retries     = 0
      timeout         = each.value.timeout

      containers {
        image = var.analytics_jobs_image
        args  = each.value.args

        resources {
          limits = {
            cpu    = "1"
            memory = each.value.memory
          }
        }

        dynamic "env" {
          for_each = each.value.env
          content {
            name  = env.key
            value = env.value
          }
        }

        # Read at `latest` when an execution starts.
        dynamic "env" {
          for_each = each.value.secrets
          content {
            name = env.key
            value_source {
              secret_key_ref {
                secret  = env.value
                version = "latest"
              }
            }
          }
        }
      }

      # No `vpc_access`: everything the Jobs reach is on the public internet.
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
    google_project_service.analytics_jobs,
    google_project_iam_member.analytics_job_user,
    google_project_iam_member.analytics_job_job_user,
    google_bigquery_dataset_access.analytics_writer,
    google_bigquery_dataset_access.analytics_job_writer,
    google_secret_manager_secret_iam_member.analytics_job_secret_accessor,
    google_cloud_run_v2_service_iam_member.analytics_replay_apis_invoker,
    google_cloud_run_v2_service_iam_member.analytics_topics_apis_invoker,
    google_storage_bucket_iam_member.analytics_origin_catalogue_reader,
  ]
}

output "analytics_job_names" {
  description = "Names of the analytics Jobs by command (dbt, edge, grade, freshness, repos, lighthouse, replay, citations, topics-variables, topics-turns, topics-specs, call-specs, ga4-user-ranges), empty while analytics_jobs_enabled is false."
  value       = { for name, job in google_cloud_run_v2_job.analytics : name => job.name }
}

# `gcloud run jobs update --image` needs roles/run.developer on the Job and
# actAs on the account the new revision runs as.
resource "google_cloud_run_v2_job_iam_member" "analytics_deployer_developer" {
  for_each = google_cloud_run_v2_job.analytics

  project  = each.value.project
  location = each.value.location
  name     = each.value.name
  role     = "roles/run.developer"
  member   = google_service_account.analytics_deployer.member
}

# The freshness Job runs as the dbt Job's account, whose grant is the dbt
# entry's. Two resources with one binding would remove it for both when either
# is destroyed.
resource "google_service_account_iam_member" "analytics_deployer_act_as" {
  for_each = { for name, job in local.analytics_jobs_created : name => job if name != "freshness" }

  service_account_id = each.value.account.name
  role               = "roles/iam.serviceAccountUser"
  member             = google_service_account.analytics_deployer.member
}

resource "google_service_account" "analytics_scheduler" {
  count = local.analytics_jobs_count

  account_id   = "${var.namespace}-analytics-scheduler"
  display_name = "${var.namespace} analytics Jobs Cloud Scheduler trigger"
  description  = "Starts the analytics Jobs on their schedules. Holds roles/run.invoker on each Job and nothing else."
}

resource "google_cloud_run_v2_job_iam_member" "analytics_scheduler_invoker" {
  for_each = google_cloud_run_v2_job.analytics

  project  = each.value.project
  location = each.value.location
  name     = each.value.name
  role     = "roles/run.invoker"
  member   = google_service_account.analytics_scheduler[0].member
}

resource "google_cloud_scheduler_job" "analytics" {
  for_each = local.analytics_job_triggers

  name      = "${var.namespace}-analytics-${each.key}-tick"
  region    = var.region
  schedule  = each.value.schedule
  time_zone = "Etc/UTC"

  http_target {
    http_method = "POST"
    uri         = "https://${var.region}-run.googleapis.com/apis/run.googleapis.com/v1/namespaces/${var.project_id}/jobs/${google_cloud_run_v2_job.analytics[each.key].name}:run"

    oauth_token {
      service_account_email = google_service_account.analytics_scheduler[0].email
      scope                 = "https://www.googleapis.com/auth/cloud-platform"
    }
  }

  depends_on = [
    google_project_service.analytics_jobs,
    google_cloud_run_v2_job_iam_member.analytics_scheduler_invoker,
  ]
}

locals {
  analytics_job_not_succeeding_hours = {
    dbt               = 9
    edge              = 3
    freshness         = 9
    "call-specs"      = 5
    "ga4-user-ranges" = 26
  }
}

# A single failed run of an hourly or 4-hourly Job raises nothing, since the
# next run makes it good. The edge Job has three hours. The 4-hourly dbt and
# freshness Jobs have nine: one failed run puts eight hours between two
# successes, and the ninth is slack. The call-specs Job skips 04:35 to 06:35, so
# two successes can be four hours apart, and its fifth hour covers one failed
# run beside the gap. The daily GA4 user ranges Job has a day plus two hours.
#
# The PromQL condition also fires when the series is absent, so it catches a Job
# that has never succeeded. A `condition_absent` misses that, because it needs a
# data point written after the policy is created. A new policy with no success
# in its window opens within minutes and closes after the first success.
resource "google_monitoring_alert_policy" "analytics_job_not_succeeding" {
  for_each = { for name, job in local.analytics_job_triggers : name => local.analytics_job_not_succeeding_hours[name] if contains(keys(local.analytics_job_not_succeeding_hours), name) }

  project      = var.project_id
  display_name = "${google_cloud_run_v2_job.analytics[each.key].name} Job not succeeding"
  combiner     = "OR"

  conditions {
    display_name = "no succeeded ${google_cloud_run_v2_job.analytics[each.key].name} execution in ${each.value} hours"

    condition_prometheus_query_language {
      query               = "(sum(sum_over_time(run_googleapis_com:job_completed_execution_count{monitored_resource=\"cloud_run_job\",job_name=\"${google_cloud_run_v2_job.analytics[each.key].name}\",location=\"${var.region}\",result=\"succeeded\"}[${each.value}h])) < 1) or absent_over_time(run_googleapis_com:job_completed_execution_count{monitored_resource=\"cloud_run_job\",job_name=\"${google_cloud_run_v2_job.analytics[each.key].name}\",location=\"${var.region}\",result=\"succeeded\"}[${each.value}h])"
      duration            = "0s"
      evaluation_interval = "300s"
    }
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "604800s"
  }
}

# A failed run alerts at once for Jobs whose next run is a day or more away, and
# for freshness, whose failure is the alert itself: a source the dbt build reads
# has stopped arriving, or the build has stopped writing it. The dbt, edge and
# call-specs Jobs are left out, since `analytics_job_not_succeeding` catches a
# run of failures, and the rows call-specs loses alert through
# `analytics_call_specs_lost`.
resource "google_monitoring_alert_policy" "analytics_job_failed" {
  for_each = { for name, job in local.analytics_jobs_created : name => job if contains(["grade", "freshness", "repos", "lighthouse", "replay", "citations", "topics-variables", "topics-turns", "topics-specs", "ga4-user-ranges"], name) }

  project      = var.project_id
  display_name = "${google_cloud_run_v2_job.analytics[each.key].name} Job execution failed"
  combiner     = "OR"

  conditions {
    display_name = "${google_cloud_run_v2_job.analytics[each.key].name} execution completed as failed"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND resource.labels.job_name=\"${google_cloud_run_v2_job.analytics[each.key].name}\" AND resource.labels.location=\"${var.region}\" AND metric.type=\"run.googleapis.com/job/completed_execution_count\" AND metric.labels.result=\"failed\""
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

# One day's schedule plus two hours' slack. A `condition_absent` caps the
# absence at 23.5 hours, so this is PromQL, as in
# `analytics_job_not_succeeding`. It opens within minutes of the flag being
# switched on and closes after the Job's first success.
resource "google_monitoring_alert_policy" "analytics_grade_not_succeeding" {
  count = local.analytics_jobs_count

  project      = var.project_id
  display_name = "${google_cloud_run_v2_job.analytics["grade"].name} Job not succeeding"
  combiner     = "OR"

  conditions {
    display_name = "no succeeded ${google_cloud_run_v2_job.analytics["grade"].name} execution in 26 hours"

    condition_prometheus_query_language {
      query               = "(sum(sum_over_time(run_googleapis_com:job_completed_execution_count{monitored_resource=\"cloud_run_job\",job_name=\"${google_cloud_run_v2_job.analytics["grade"].name}\",location=\"${var.region}\",result=\"succeeded\"}[26h])) < 1) or absent_over_time(run_googleapis_com:job_completed_execution_count{monitored_resource=\"cloud_run_job\",job_name=\"${google_cloud_run_v2_job.analytics["grade"].name}\",location=\"${var.region}\",result=\"succeeded\"}[26h])"
      duration            = "0s"
      evaluation_interval = "300s"
    }
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "604800s"
  }
}

# Catches a paused trigger or a deleted Job, which fail no run. It exists only
# for a probe switched on in `analytics_probes_enabled`, whose canary execution
# has already succeeded, so it opens only if the probe then stops succeeding.
resource "google_monitoring_alert_policy" "analytics_probe_not_succeeding" {
  for_each = { for name in local.analytics_probes_active : name => local.analytics_probes[name] if contains(keys(local.analytics_probes), name) && contains(keys(local.analytics_jobs_created), name) }

  project      = var.project_id
  display_name = "${google_cloud_run_v2_job.analytics[each.key].name} Job not succeeding"
  combiner     = "OR"

  conditions {
    display_name = "no succeeded ${google_cloud_run_v2_job.analytics[each.key].name} execution in ${each.value.lookback_hours} hours"

    condition_prometheus_query_language {
      query               = "(sum(sum_over_time(run_googleapis_com:job_completed_execution_count{monitored_resource=\"cloud_run_job\",job_name=\"${google_cloud_run_v2_job.analytics[each.key].name}\",location=\"${var.region}\",result=\"succeeded\"}[${each.value.lookback_hours}h])) < 1) or absent_over_time(run_googleapis_com:job_completed_execution_count{monitored_resource=\"cloud_run_job\",job_name=\"${google_cloud_run_v2_job.analytics[each.key].name}\",location=\"${var.region}\",result=\"succeeded\"}[${each.value.lookback_hours}h])"
      duration            = "0s"
      evaluation_interval = each.value.evaluation_interval
    }
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "604800s"
  }
}

# The extract never reads again an object it records as `unreadable` (it cannot
# be decompressed) or `rejected` (`EDGE_REJECT_OBJECTS` names it), and one
# `deleted` between the listing and the read is skipped. The object's deliveries
# are lost however the run ends, so this counts the run summaries where any of
# the three is above zero. Counts have no leading zero, so [1-9] matches any
# count from 1 up.
resource "google_logging_metric" "analytics_edge_objects_lost" {
  count = local.analytics_jobs_count

  name    = "${var.namespace}-analytics-edge-objects-lost"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.analytics["edge"].name}"
    resource.labels.location="${var.region}"
    textPayload=~"^run summary: .* (rejected|unreadable|deleted)=[1-9]"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

# Waits for the new metric to reach Cloud Monitoring before the policy names it.
resource "time_sleep" "analytics_edge_objects_lost_metric_propagation" {
  count = local.analytics_jobs_count

  depends_on      = [google_logging_metric.analytics_edge_objects_lost]
  create_duration = "120s"
}

resource "google_monitoring_alert_policy" "analytics_edge_objects_lost" {
  count = local.analytics_jobs_count

  project      = var.project_id
  display_name = "${google_cloud_run_v2_job.analytics["edge"].name} lost rejected, unreadable or deleted objects"
  combiner     = "OR"

  depends_on = [time_sleep.analytics_edge_objects_lost_metric_propagation]

  conditions {
    display_name = "run summary with rejected, unreadable or deleted above zero"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.analytics_edge_objects_lost[0].name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      # `ALIGN_SUM`, since Cloud Logging writes a zero sample in the interval
      # beside each non-zero one, which `ALIGN_COUNT` would count as a run.
      aggregations {
        alignment_period   = "300s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "3600s"
  }
}

# The Job logs one `observation_spec_lost` line for each observation row that
# fails its last attempt. The run itself succeeds, so no Job policy sees it.
resource "google_logging_metric" "analytics_call_specs_lost" {
  count = local.analytics_jobs_count

  name    = "${var.namespace}-analytics-call-specs-lost"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.analytics["call-specs"].name}"
    resource.labels.location="${var.region}"
    jsonPayload.event="observation_spec_lost"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

resource "time_sleep" "analytics_call_specs_lost_metric_propagation" {
  count = local.analytics_jobs_count

  depends_on      = [google_logging_metric.analytics_call_specs_lost]
  create_duration = "120s"
}

resource "google_monitoring_alert_policy" "analytics_call_specs_lost" {
  count = local.analytics_jobs_count

  project      = var.project_id
  display_name = "${google_cloud_run_v2_job.analytics["call-specs"].name} lost observation rows"
  combiner     = "OR"

  depends_on = [time_sleep.analytics_call_specs_lost_metric_propagation]

  conditions {
    display_name = "observation_spec_lost line logged"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.analytics_call_specs_lost[0].name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "300s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  notification_channels = local.alert_notification_channels

  alert_strategy {
    auto_close = "3600s"
  }
}

# A dbt test at severity warn that finds rows lets the build succeed, so no Job
# policy sees it. The metric counts the WARN result lines of three
# reconciliation tests, which compare a producer's feeds per day, and of two
# that guard the delivery-line cutover. A standing warning logs again on each
# 4-hourly run.
resource "google_logging_metric" "analytics_reconcile_warned" {
  count = local.analytics_jobs_count

  name    = "${var.namespace}-analytics-reconcile-warned"
  project = var.project_id
  filter  = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="${google_cloud_run_v2_job.analytics["dbt"].name}"
    resource.labels.location="${var.region}"
    textPayload=~" WARN [0-9]+ (assert_reconcile_(dfo_apis|mcp|studio)|assert_backfill_deliveries_counts_are_frozen|assert_delivery_line_cutover_vars_match_the_data) "
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

resource "time_sleep" "analytics_reconcile_warned_metric_propagation" {
  count = local.analytics_jobs_count

  depends_on      = [google_logging_metric.analytics_reconcile_warned]
  create_duration = "120s"
}

resource "google_monitoring_alert_policy" "analytics_reconcile_warned" {
  count = local.analytics_jobs_count

  project      = var.project_id
  display_name = "${google_cloud_run_v2_job.analytics["dbt"].name} reconciliation test warned"
  combiner     = "OR"

  depends_on = [time_sleep.analytics_reconcile_warned_metric_propagation]

  conditions {
    display_name = "WARN result line for a reconciliation or delivery-line cutover test"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.analytics_reconcile_warned[0].name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      # The metric writes zero samples between runs, so a window shorter than
      # the gap between two runs' WARN lines would close the incident and open a
      # new one each run. That gap is at most 17100 s: 4 hours plus the 2700 s
      # Job timeout. The 18000 s window adds 900 s for start-up latency. Cloud
      # Monitoring caps an alignment period at 90000 s.
      aggregations {
        alignment_period   = "18000s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }

  notification_channels = local.alert_notification_channels

  # Closes the incident if the metric stops reporting. Otherwise it closes once
  # the 18000 s window has no WARN line.
  alert_strategy {
    auto_close = "18000s"
  }
}
