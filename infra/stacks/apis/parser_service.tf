# The search query parser: a fine-tuned FunctionGemma pair (the full model and
# a 65k-vocabulary slice of it) behind one HTTP app, built from
# DevelopmentFinanceObservatory/search-parser's deploy/serve/Dockerfile. The apis service POSTs each raw_text
# search query to its /parse route and falls back to Gemini on any failure, so
# the service is an accelerator the apis service can lose.
#
# Declared directly rather than through ../../modules/cloud-run-service: that
# module leaves the execution environment unset and hands the image to a CI
# deployer through lifecycle.ignore_changes. No repository deploys this image, so Terraform
# owns it here and an image change rolls the service on apply.
#
# Gated on var.parser_service in two steps, since the service's first
# revision needs an image and the image needs the repository. Null, the
# default, declares nothing here and leaves SEARCH_PARSER_SERVICE_URL unset on
# the apis service, which then reads every raw_text query with the Gemini
# fallback. Set with image null, it declares only the search-parser Artifact
# Registry repository. Set with an image pushed there, it declares the
# service, its account and the apis invoker grant. README "Search query
# parser" gives the bring-up order.

variable "parser_service" {
  description = "The search query parser service. Set, it declares the search-parser Artifact Registry repository. image is the full path of a search-parser deploy/serve image pushed to that repository, pinned by digest; it must exist before apply because Terraform creates the first revision from it, and null declares the repository alone. model is the model pair id the image serves, as its /health reply reports it, set on the apis service as SEARCH_PARSER_SERVICE_MODEL. timeout_s is the apis client's limit on one parse call (SEARCH_PARSER_SERVICE_TIMEOUT_S), kept short so a failed call still leaves time for the Gemini fallback. Null declares no service."
  type = object({
    image     = optional(string)
    model     = string
    timeout_s = optional(number, 2)
  })
  default = null

  validation {
    condition     = var.parser_service == null ? true : (var.parser_service.timeout_s > 0 && var.parser_service.timeout_s < 10)
    error_message = "parser_service.timeout_s must be above 0 and below 10 seconds, so a query the parser fails still has time to fall back to Gemini."
  }
}

variable "parser_min_instances" {
  description = "Instances of the parser service kept warm. Zero lets it stop when idle: the first query after that waits on a 5 to 8 s cold start, so the apis client times out and reads it with Gemini."
  type        = number
  default     = 1

  validation {
    condition     = contains([0, 1, 2], var.parser_min_instances)
    error_message = "parser_min_instances must be 0, 1 or 2, the service's maximum."
  }
}

locals {
  parser_repository_enabled = var.parser_service != null
  parser_service_enabled    = local.parser_repository_enabled ? var.parser_service.image != null : false

  # Merged into module.apis_service's env_vars (main.tf).
  parser_service_env = local.parser_service_enabled ? {
    SEARCH_PARSER_SERVICE_URL       = google_cloud_run_v2_service.parser[0].uri
    SEARCH_PARSER_SERVICE_MODEL     = var.parser_service.model
    SEARCH_PARSER_SERVICE_TIMEOUT_S = tostring(var.parser_service.timeout_s)
  } : {}
}

# The parser images, pushed by hand from DevelopmentFinanceObservatory/search-parser (README "Search query
# parser"). The cleanup policy matches dc_workshop.tf's repository: a keep
# rule wins over a delete rule, so the ten newest images survive for a
# rollback whatever their age. The Cloud Run service agent reads images from
# a repository in its own project with no grant.
resource "google_artifact_registry_repository" "parser" {
  count = local.parser_repository_enabled ? 1 : 0

  project       = var.project_id
  location      = var.region
  repository_id = "search-parser"
  format        = "DOCKER"
  description   = "Images of the search query parser service, built from DevelopmentFinanceObservatory/search-parser's deploy/serve/Dockerfile"

  cleanup_policy_dry_run = false

  cleanup_policies {
    id     = "keep-recent"
    action = "KEEP"
    most_recent_versions {
      keep_count = 10
    }
  }

  cleanup_policies {
    id     = "delete-stale"
    action = "DELETE"
    condition {
      older_than = "2592000s"
      tag_state  = "TAGGED"
    }
  }
}

# Runs no Google API calls and reads no secret or bucket, so it holds no role.
resource "google_service_account" "parser" {
  count = local.parser_service_enabled ? 1 : 0

  project      = var.project_id
  account_id   = "${var.namespace}-search-parser-run"
  display_name = "${var.namespace}-search-parser Cloud Run runtime identity"
  description  = "Runs the search query parser service; holds no project roles"
}

resource "google_cloud_run_v2_service" "parser" {
  count = local.parser_service_enabled ? 1 : 0

  name     = "${var.namespace}-search-parser"
  location = var.region
  project  = var.project_id

  deletion_protection = var.stateless_deletion_protection

  template {
    service_account = google_service_account.parser[0].email

    # gen2 with concurrency 8 and four slots per llama-server (the image's
    # PARALLEL default) handed 4.4% and 8.9% of a busy-day schedule to the
    # fallback in two runs, against 41% and 96% at concurrency 4 with two
    # slots. Eight slots at concurrency 16 handed off 21%. All were
    # measured with 4 GiB and llama-server's prompt cache on.
    execution_environment            = "EXECUTION_ENVIRONMENT_GEN2"
    max_instance_request_concurrency = 8

    # One warm instance, the default, keeps a cold start (5 to 8 s to ready) off the first
    # query. Two instances kept up with 8.3 requests per second on average,
    # and the second took 4 to 10 s to start under a burst, also with 4 GiB.
    scaling {
      min_instance_count = var.parser_min_instances
      max_instance_count = 2
    }

    # Each llama-server call is cut at 7.5 s inside the app, and the apis
    # client gives up after parser_service.timeout_s, so a request held
    # longer has no reader.
    timeout = "10s"

    containers {
      image = var.parser_service.image

      ports {
        container_port = 8080
      }

      # Four vCPU for the image's THREADS=4: each llama-server takes every
      # vCPU, since 94% of requests use only the sliced model. 2 GiB is the
      # least that Cloud Run allows with 4 vCPU. Memory stayed at 22% of it
      # over 4,000 different questions, four at once, and at 23% with twelve
      # at once, with the prompt cache below off.
      resources {
        limits = {
          cpu    = "4"
          memory = "2Gi"
        }
        cpu_idle          = true
        startup_cpu_boost = true
      }

      # llama-server keeps the state of finished prompts in memory, up to 8 GiB
      # in each of the two servers by default, so memory grew with every new
      # question: from 11% to 30% of 4 GiB over the same 4,000. 0 turns that
      # cache off.
      env {
        name  = "LLAMA_ARG_CACHE_RAM"
        value = "0"
      }

      # /health answers 200 only once both llama-servers answer their own,
      # so no request reaches an instance still loading a model.
      startup_probe {
        period_seconds    = 1
        timeout_seconds   = 1
        failure_threshold = 60

        http_get {
          path = "/health"
        }
      }
    }
  }
}

# The apis service calls /parse with an ID token minted as its runtime
# account from the metadata server, for the audience of the URL's origin.
resource "google_cloud_run_v2_service_iam_member" "parser_invoker_apis" {
  count = local.parser_service_enabled ? 1 : 0

  project  = var.project_id
  location = var.region
  name     = google_cloud_run_v2_service.parser[0].name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${module.apis_service.runtime_service_account_email}"
}

output "parser_repository" {
  description = "Docker path of the search-parser Artifact Registry repository, the push target for parser images. Null when var.parser_service is null."
  value       = one([for r in google_artifact_registry_repository.parser : "${r.location}-docker.pkg.dev/${r.project}/${r.repository_id}"])
}

output "parser_service_url" {
  description = "URL of the search query parser service, which the apis service reads as SEARCH_PARSER_SERVICE_URL. Null when var.parser_service is null."
  value       = one(google_cloud_run_v2_service.parser[*].uri)
}
