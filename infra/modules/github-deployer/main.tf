resource "google_service_account" "this" {
  project      = var.project_id
  account_id   = var.account_id
  display_name = var.display_name != "" ? var.display_name : var.account_id
  description  = var.description
}

locals {
  # Who may impersonate the SA, in precedence order:
  #   - wif_environment and wif_ref: a job that declares that GitHub Environment
  #     and runs on that ref (attribute.repo_env_ref). Use it for an image
  #     deployer. With the Environment alone, its deployment branch policy
  #     decides which refs deploy, and the service repository can widen that
  #     with no change here.
  #   - wif_environment alone: a job that declares that GitHub Environment
  #     (attribute.repo_environment). A job that declares none maps to the bare
  #     repository id, which cannot collide with a <repository_id>:<value> member.
  #   - wif_ref alone: a run on that ref (attribute.repo_ref). With branch
  #     protection on the ref, only reviewed, merged code can.
  #   - neither: any workflow in var.repository.
  #
  # No mode matches the raw `sub` claim. GitHub is changing its shape from
  # `repo:<owner>/<repo>` to `repo:<owner>@<owner_id>/<repo>@<repo_id>` one
  # repository at a time, and a member that matches it would then be denied while
  # plans stay clean.
  #
  # The scoped modes use repository_id because a rename or transfer preserves it,
  # while a member with the name would match nothing. The default mode uses the
  # name and has that exposure.
  wif_member = (
    var.wif_environment != null && var.wif_ref != null ? "principalSet://iam.googleapis.com/projects/${var.project_number}/locations/global/workloadIdentityPools/${var.pool_id}/attribute.repo_env_ref/${var.repository_id}:${var.wif_environment}:${var.wif_ref}" :
    var.wif_environment != null ? "principalSet://iam.googleapis.com/projects/${var.project_number}/locations/global/workloadIdentityPools/${var.pool_id}/attribute.repo_environment/${var.repository_id}:${var.wif_environment}" :
    var.wif_ref != null ? "principalSet://iam.googleapis.com/projects/${var.project_number}/locations/global/workloadIdentityPools/${var.pool_id}/attribute.repo_ref/${var.repository_id}:${var.wif_ref}" :
    "principalSet://iam.googleapis.com/projects/${var.project_number}/locations/global/workloadIdentityPools/${var.pool_id}/attribute.repository/${var.repository}"
  )
}

resource "google_service_account_iam_member" "wif" {
  service_account_id = google_service_account.this.name
  role               = "roles/iam.workloadIdentityUser"
  member             = local.wif_member

  lifecycle {
    # A changed member replaces the binding. Without create_before_destroy, a
    # deploy that authenticates between destroy and create gets a 403. Two
    # members at once only over-permit for a moment.
    create_before_destroy = true

  }
}

resource "google_project_iam_member" "project_roles" {
  for_each = toset(var.project_roles)
  project  = var.project_id
  role     = each.value
  member   = google_service_account.this.member
}

# For roles Artifact Registry grants per repository (e.g.
# artifactregistry.writer), so an image deployer cannot write to every
# repository in the project.
resource "google_artifact_registry_repository_iam_member" "repository_roles" {
  for_each = {
    for entry in var.artifact_registry_repositories :
    # repository_id is unique only within a location.
    "${entry.location}:${entry.repository_id}:${entry.role}" => entry
  }

  project    = var.project_id
  location   = each.value.location
  repository = each.value.repository_id
  role       = each.value.role
  member     = google_service_account.this.member
}

resource "google_storage_bucket_iam_member" "state_bucket" {
  count  = var.state_bucket != null ? 1 : 0
  bucket = var.state_bucket
  role   = var.state_bucket_role
  member = google_service_account.this.member

  dynamic "condition" {
    for_each = var.state_bucket_object_prefixes != null ? [1] : []
    content {
      title = "state-bucket-object-prefixes"
      # GCS rejects a condition with more than 12 logical operators, so the
      # object arm tests resource.type once and ORs the prefixes inside it.
      expression = join(" || ", [
        "(resource.type == \"storage.googleapis.com/Bucket\" && resource.name == \"projects/_/buckets/${var.state_bucket}\")",
        "(resource.type == \"storage.googleapis.com/Object\" && (${join(" || ", [
          for prefix in var.state_bucket_object_prefixes :
          "resource.name.startsWith(\"projects/_/buckets/${var.state_bucket}/objects/${prefix}\")"
        ])}))",
      ])
    }
  }

  lifecycle {
    # A changed condition replaces the binding. Without create_before_destroy
    # the grantee loses all bucket access between destroy and create.
    create_before_destroy = true
  }
}
