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

# These are the pointer formats read by the API image. Review both names
# alongside release/format.py and origin_catalogue/serving/artifact_tables.py
# when deploying a new reader format.
data "google_storage_bucket_object_content" "release" {
  bucket = var.release_bucket
  name   = "format-6/current.json"
}

data "google_storage_bucket_object_content" "catalogue" {
  bucket = var.catalogue_bucket
  name   = "format-8/current.json"
}

locals {
  release_id = jsondecode(data.google_storage_bucket_object_content.release.content).release_id
  build_id   = jsondecode(data.google_storage_bucket_object_content.catalogue.content).build_id
  # release_documents._uri uses the Python Boolean spelling. Both jobs and
  # the API use the default ORIGIN_CATALOGUE_UN_SYSTEM_ENABLED=true.
  document = "graph-documents-v1/${local.release_id}/${sha256("${local.build_id}:True")}.json.gz"

  required = merge({
    release   = { bucket = var.release_bucket, name = "manifests/${local.release_id}.json" }
    catalogue = { bucket = var.catalogue_bucket, name = "format-8/versions/${local.build_id}/manifest.json" }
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
      condition     = contains(self.bucket_objects[*].name, each.value.name)
      error_message = "Missing gs://${each.value.bucket}/${each.value.name}. Publish both inputs, then run release_documents --current before enabling warm startup."
    }
  }
}
