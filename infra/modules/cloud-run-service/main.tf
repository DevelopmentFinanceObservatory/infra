locals {
  # GCP caps service account ids at 30 characters.
  runtime_account_id = substr("${var.service_name}-run", 0, 30)

  # Derived from what the service mounts, so that the grants cannot drift. A
  # secret that moves from secret_env_vars to retained_secret_ids keeps its
  # for_each key, so its grant stays in place through the swap.
  secret_ids = setunion(
    [for e in var.secret_env_vars : e.secret_id],
    [for mount in var.secret_file_mounts : mount.secret_id],
    var.retained_secret_ids,
  )
}

resource "google_service_account" "runtime" {
  project      = var.project_id
  account_id   = local.runtime_account_id
  display_name = "${var.service_name} Cloud Run runtime identity"
}

# Only on the secrets this service references, never on the project.
resource "google_secret_manager_secret_iam_member" "runtime_secret_access" {
  for_each  = local.secret_ids
  secret_id = each.value
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.runtime.member
}

# Each `gcloud run services update --image` creates a revision that runs as this
# account, which needs actAs on it, so an image-only deploy fails without this
# grant.
resource "google_service_account_iam_member" "deployer_act_as" {
  for_each           = toset(var.deployer_members)
  service_account_id = google_service_account.runtime.name
  role               = "roles/iam.serviceAccountUser"
  member             = each.value
}

resource "google_cloud_run_v2_service" "this" {
  name     = var.service_name
  location = var.region
  project  = var.project_id

  deletion_protection = var.deletion_protection

  ingress = var.ingress

  # Across every revision receiving traffic, unlike the per-revision
  # template.scaling below. See the README's "Service-level instance cap".
  dynamic "scaling" {
    for_each = var.service_max_instances != null ? [var.service_max_instances] : []
    content {
      max_instance_count = scaling.value
    }
  }

  template {
    service_account  = google_service_account.runtime.email
    session_affinity = var.session_affinity

    scaling {
      min_instance_count = var.min_instances
      max_instance_count = var.max_instances
    }

    # The ids go into an annotation that nothing reads, since a module-level
    # depends_on would force a cycle through runtime_service_account_email. See
    # the README's "Ordering a revision on out-of-module resources".
    annotations = length(var.readiness_dependencies) > 0 ? {
      "readiness-dependencies" = join(",", var.readiness_dependencies)
    } : {}

    timeout = "${var.timeout_seconds}s"

    max_instance_request_concurrency = var.max_request_concurrency

    dynamic "volumes" {
      for_each = var.secret_file_mounts
      content {
        name = volumes.key
        secret {
          secret = volumes.value.secret_id
          items {
            path    = volumes.value.file_name
            version = volumes.value.version
          }
        }
      }
    }

    containers {
      image = var.bootstrap_image

      ports {
        container_port = var.container_port
      }

      dynamic "env" {
        for_each = var.env_vars
        content {
          name  = env.key
          value = env.value
        }
      }

      dynamic "env" {
        for_each = var.secret_env_vars
        content {
          name = env.key
          value_source {
            secret_key_ref {
              secret  = env.value.secret_id
              version = env.value.version
            }
          }
        }
      }

      dynamic "volume_mounts" {
        for_each = var.secret_file_mounts
        content {
          name       = volume_mounts.key
          mount_path = volume_mounts.value.mount_path
        }
      }

      # Set explicitly: with limits present and cpu_idle omitted, the provider
      # sends false, which keeps CPU allocated continuously.
      resources {
        limits = {
          cpu    = var.cpu
          memory = var.memory
        }
        cpu_idle          = var.cpu_idle
        startup_cpu_boost = var.startup_cpu_boost
      }

      # Always set, because the provider keeps the last startup_probe when the
      # block is absent, so an HTTP probe could not be removed. With
      # `startup_http_probe` null this is Cloud Run's default TCP probe (one try
      # of up to 240 s). The HTTP path must also answer 200 on
      # `bootstrap_image`, or the first apply fails.
      startup_probe {
        period_seconds    = var.startup_http_probe != null ? var.startup_http_probe.period_seconds : 240
        timeout_seconds   = var.startup_http_probe != null ? var.startup_http_probe.timeout_seconds : 240
        failure_threshold = var.startup_http_probe != null ? var.startup_http_probe.failure_threshold : 1

        dynamic "http_get" {
          for_each = var.startup_http_probe != null ? [var.startup_http_probe.path] : []
          content {
            path = http_get.value
          }
        }

        dynamic "tcp_socket" {
          for_each = var.startup_http_probe == null ? [true] : []
          content {}
        }
      }

      dynamic "liveness_probe" {
        for_each = var.liveness_http_probe != null ? [var.liveness_http_probe] : []
        content {
          period_seconds    = liveness_probe.value.period_seconds
          timeout_seconds   = liveness_probe.value.timeout_seconds
          failure_threshold = liveness_probe.value.failure_threshold

          http_get {
            path = liveness_probe.value.path
          }
        }
      }
    }

    # PRIVATE_RANGES_ONLY is fixed because a consumer-psc-network subnet has no
    # NAT gateway, so ALL_TRAFFIC would send calls to public APIs, such as
    # Gemini, through a network with no route out.
    dynamic "vpc_access" {
      for_each = var.vpc_access != null ? [var.vpc_access] : []
      content {
        egress = "PRIVATE_RANGES_ONLY"

        network_interfaces {
          network    = vpc_access.value.network
          subnetwork = vpc_access.value.subnetwork
        }
      }
    }
  }

  lifecycle {
    # The owning repository's CI changes the image with `gcloud run services
    # update`, and the next apply would revert it without this.
    #
    # That command also stamps itself into client and client_version. Without
    # them here every plan after a deploy proposes nulling them, and the stack
    # never plans clean.
    #
    # The stack READMEs roll a service onto a new revision with
    # `--update-labels`. Without the labels here the next apply would remove
    # them and roll another one.
    ignore_changes = [
      template[0].containers[0].image,
      template[0].labels,
      client,
      client_version,
    ]
  }

  depends_on = [google_secret_manager_secret_iam_member.runtime_secret_access]
}

resource "google_cloud_run_v2_service_iam_member" "public" {
  count    = var.allow_unauthenticated ? 1 : 0
  project  = google_cloud_run_v2_service.this.project
  location = google_cloud_run_v2_service.this.location
  name     = google_cloud_run_v2_service.this.name
  role     = "roles/run.invoker"
  member   = "allUsers"
}

# On this service alone: it covers run.services.get and run.services.update,
# which is all an image-only deploy needs.
resource "google_cloud_run_v2_service_iam_member" "deployer_run_developer" {
  for_each = toset(var.deployer_members)
  project  = google_cloud_run_v2_service.this.project
  location = google_cloud_run_v2_service.this.location
  name     = google_cloud_run_v2_service.this.name
  role     = "roles/run.developer"
  member   = each.value
}
