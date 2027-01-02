# Reads raw_text search queries with a fine-tuned FunctionGemma pair. The apis
# service falls back to Gemini on any failure, so search works without it.
# Declared directly because ../../modules/cloud-run-service sets no execution
# environment and leaves the image to a CI deployer. No repository deploys this
# image, so an image change here rolls the service on apply.
# The first revision needs an image and the image needs the repository, so
# bring-up takes two applies: `parser_service` with image null declares the
# repository alone, and with an image the service too. Null declares nothing,
# and Gemini reads every query. README "Search query parser" has the steps.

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

  parser_service_env = local.parser_service_enabled ? {
    SEARCH_PARSER_SERVICE_URL       = google_cloud_run_v2_service.parser[0].uri
    SEARCH_PARSER_SERVICE_MODEL     = var.parser_service.model
    SEARCH_PARSER_SERVICE_TIMEOUT_S = tostring(var.parser_service.timeout_s)
  } : {}
}

# Pushed by hand. A keep rule wins over a delete rule, so the ten newest images
# stay for a rollback whatever their age.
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

    # In load tests, concurrency 8 with four slots per llama-server (the image's
    # PARALLEL default) sent fewer queries to the Gemini fallback than
    # concurrency 4 with two slots or 16 with eight.
    execution_environment            = "EXECUTION_ENVIRONMENT_GEN2"
    max_instance_request_concurrency = 8

    # A cold start takes 5 to 8 s, so one instance stays warm by default. Two
    # kept up with 8 requests per second.
    scaling {
      min_instance_count = var.parser_min_instances
      max_instance_count = 2
    }

    # The app cuts each llama-server call at 7.5 s, and the apis client gives up
    # after parser_service.timeout_s, so nobody waits longer.
    timeout = "10s"

    containers {
      image = var.parser_service.image

      ports {
        container_port = 8080
      }

      # Four vCPU for the image's THREADS=4. 2 GiB is the least that Cloud Run
      # allows with 4 vCPU, and is enough with the prompt cache below off.
      resources {
        limits = {
          cpu    = "4"
          memory = "2Gi"
        }
        cpu_idle          = true
        startup_cpu_boost = true
      }

      # By default each of the two llama-servers keeps up to 8 GiB of finished
      # prompts, so memory grows with every new question. 0 turns that off.
      env {
        name  = "LLAMA_ARG_CACHE_RAM"
        value = "0"
      }

      # /health answers 200 only once both llama-servers have loaded their
      # models.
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
