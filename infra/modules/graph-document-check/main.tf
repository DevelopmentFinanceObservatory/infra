terraform {
  required_version = ">= 1.11"
  required_providers {
    google = {
      source = "hashicorp/google"
    }
  }
}

variable "release_bucket" {
  type = string
}

variable "catalogue_bucket" {
  type = string
}

variable "warm_before_ready" {
  type = bool
}

variable "formats" {
  description = "Reader versions supplied by the stack and checked by the candidate image."
  type        = object({ release = number, catalogue = number })
  default     = { release = 6, catalogue = 8 }
  validation {
    condition     = alltrue([for n in var.formats : n > 0 && n == floor(n)])
    error_message = "Use positive integer reader versions."
  }
}

variable "activation_only" {
  description = "For a persistent service, require a document on activation and warn about later drift. Standalone preflight plans always check strictly."
  type        = bool
  default     = false
}

variable "service" {
  description = "Existing API service to verify before accepting a previous activation record."
  type        = object({ project = string, location = string, name = string })
  default     = null
}

data "google_cloud_run_v2_service" "live" {
  count    = var.warm_before_ready && var.service != null ? 1 : 0
  project  = var.service.project
  location = var.service.location
  name     = var.service.name
}

# A successful guard can survive a failed service update. Only relax the
# next preflight if Cloud Run actually finished deploying the warm template.
locals {
  live_warm = alltrue([for service in data.google_cloud_run_v2_service.live :
    !service.reconciling && service.generation == service.observed_generation &&
    service.latest_created_revision != "" &&
    service.latest_created_revision == service.latest_ready_revision &&
    anytrue([for env in service.template[0].containers[0].env :
      env.name == "DFO_WARM_BEFORE_READY" && env.value == "true"
    ])
  ])
}

data "google_storage_bucket_object_content" "release" {
  bucket = var.release_bucket
  name   = "format-${var.formats.release}/current.json"
}

data "google_storage_bucket_object_content" "catalogue" {
  bucket = var.catalogue_bucket
  name   = "format-${var.formats.catalogue}/current.json"
}

locals {
  release_id = jsondecode(data.google_storage_bucket_object_content.release.content).release_id
  build_id   = jsondecode(data.google_storage_bucket_object_content.catalogue.content).build_id
  # release_documents._uri uses the Python Boolean spelling. Both jobs and
  # the API use the default ORIGIN_CATALOGUE_UN_SYSTEM_ENABLED=true.
  document = "graph-documents-v1/${local.release_id}/${sha256("${local.build_id}:True")}.json.gz"

  required = merge({
    release   = { bucket = var.release_bucket, name = "manifests/${local.release_id}.json" }
    catalogue = { bucket = var.catalogue_bucket, name = "format-${var.formats.catalogue}/versions/${local.build_id}/manifest.json" }
    }, var.warm_before_ready ? {
    documents = { bucket = var.release_bucket, name = local.document }
  } : {})
}

# Only the two small pointers need their contents read into Terraform state.
data "google_storage_bucket_objects" "required" {
  for_each = local.required
  bucket   = each.value.bucket
  prefix   = each.value.name

  lifecycle {
    postcondition {
      condition     = (var.activation_only && each.key == "documents") || contains(self.bucket_objects[*].name, each.value.name)
      error_message = "Missing gs://${each.value.bucket}/${each.value.name}. Publish both inputs, then run release_documents --current before enabling warm startup."
    }
  }
}

locals {
  ready = var.warm_before_ready ? contains(data.google_storage_bucket_objects.required["documents"].bucket_objects[*].name, local.document) : true
}

# Retain the successful activation across ordinary plans. Disabling readiness
# removes this record. A change of reader formats requires a fresh check.
resource "terraform_data" "activation" {
  count            = var.activation_only && var.warm_before_ready ? 1 : 0
  input            = local.ready
  triggers_replace = var.formats
  lifecycle {
    ignore_changes = [input]
    postcondition {
      condition     = self.input && (local.ready || local.live_warm)
      error_message = "Prepare the current graph document with release_documents --current before enabling warm startup."
    }
  }
}

check "published_document" {
  assert {
    condition     = !var.activation_only || local.ready
    error_message = "The current graph document is absent. New instances can start cold. Run release_documents --current and check the publishers."
  }
}
