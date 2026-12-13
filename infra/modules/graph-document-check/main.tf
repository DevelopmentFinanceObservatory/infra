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

variable "publisher_variant" {
  description = "Read the publisher's reference for this variant. Null supports standalone checks of legacy bundles."
  type        = string
  default     = null
  validation {
    condition     = var.publisher_variant == null ? true : contains(["un", "base"], var.publisher_variant)
    error_message = "Use un or base."
  }
}

variable "service" {
  description = "Optional standalone diagnostic for an unfinished service rollout. The persistent stack never consults Cloud Run."
  type        = object({ project = string, location = string, name = string })
  default     = null
}

data "google_cloud_run_v2_service" "live" {
  count    = var.warm_before_ready && var.service != null ? 1 : 0
  project  = var.service.project
  location = var.service.location
  name     = var.service.name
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
  reference  = var.publisher_variant == null ? null : "graph-documents-v1/refs/${local.release_id}/${local.build_id}/${var.publisher_variant}.json"
}

# Missing references are drift, so check existence before reading one.
data "google_storage_bucket_objects" "reference" {
  count  = var.warm_before_ready && var.publisher_variant != null ? 1 : 0
  bucket = var.release_bucket
  prefix = local.reference
}

data "google_storage_bucket_object_content" "reference" {
  count  = length([for listing in data.google_storage_bucket_objects.reference : listing if contains(listing.bucket_objects[*].name, local.reference)])
  bucket = var.release_bucket
  name   = local.reference
}

locals {
  # Only legacy standalone bundles predate the publisher's reference.
  document       = var.publisher_variant == null ? "graph-documents-v1/${local.release_id}/${sha256("${local.build_id}:True")}.json.gz" : try(jsondecode(data.google_storage_bucket_object_content.reference[0].content).document, "")
  valid_document = startswith(local.document, "graph-documents-v1/${local.release_id}/") && endswith(local.document, ".json.gz")

  required = merge({
    release   = { bucket = var.release_bucket, name = "manifests/${local.release_id}.json" }
    catalogue = { bucket = var.catalogue_bucket, name = "format-${var.formats.catalogue}/versions/${local.build_id}/manifest.json" }
    }, var.warm_before_ready ? {
    documents = { bucket = var.release_bucket, name = local.valid_document ? local.document : "graph-documents-v1/missing-reference" }
  } : {})
}

# Only the small pointers have their contents read into Terraform state.
data "google_storage_bucket_objects" "required" {
  for_each = local.required
  bucket   = each.value.bucket
  prefix   = each.value.name

  lifecycle {
    postcondition {
      condition     = (var.activation_only && each.key == "documents") || ((each.key != "documents" || local.valid_document) && contains(self.bucket_objects[*].name, each.value.name))
      error_message = "Missing gs://${each.value.bucket}/${each.value.name}. Publish both inputs, then run release_documents --current before enabling warm startup."
    }
  }
}

locals {
  ready = var.warm_before_ready ? local.valid_document && contains(data.google_storage_bucket_objects.required["documents"].bucket_objects[*].name, local.document) : true
}

# Retain the successful activation across ordinary plans. Disabling readiness
# removes this record. A change of reader formats requires a fresh check.
resource "terraform_data" "activation" {
  count            = var.activation_only && var.warm_before_ready ? 1 : 0
  input            = local.ready
  triggers_replace = [var.formats, var.publisher_variant, var.release_bucket, var.catalogue_bucket]
  lifecycle {
    ignore_changes = [input]
    postcondition {
      condition     = self.input
      error_message = "Prepare the current graph document with release_documents --current before enabling warm startup."
    }
    # Explicit standalone diagnostics can additionally reject an unfinished update.
    postcondition {
      condition = var.service == null ? true : (local.ready || (
        data.google_cloud_run_v2_service.live[0].latest_created_revision == data.google_cloud_run_v2_service.live[0].latest_ready_revision
      ))
      error_message = "The service update did not finish and the current document is missing."
    }
  }
}

check "published_document" {
  assert {
    condition     = !var.activation_only || local.ready
    error_message = "The current graph document is absent. New instances can start cold. Run release_documents --current and check the publishers."
  }
}
