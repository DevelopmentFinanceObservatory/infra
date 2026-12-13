mock_provider "google" {}

variables {
  release_bucket    = "release"
  catalogue_bucket  = "catalogue"
  warm_before_ready = true
  activation_only   = true
  service           = { project = "project", location = "region", name = "api" }
}

override_data {
  target = data.google_storage_bucket_object_content.release
  values = { content = "{\"release_id\":\"r1\"}" }
}
override_data {
  target = data.google_storage_bucket_object_content.catalogue
  values = { content = "{\"build_id\":\"b1\"}" }
}
override_data {
  target = data.google_storage_bucket_objects.required["release"]
  values = { bucket_objects = [{ name = "manifests/r1.json" }] }
}
override_data {
  target = data.google_storage_bucket_objects.required["catalogue"]
  values = { bucket_objects = [{ name = "format-8/versions/b1/manifest.json" }] }
}



override_data {
  target = data.google_cloud_run_v2_service.live[0]
  values = {
    reconciling             = false
    generation              = "2"
    observed_generation     = "2"
    latest_created_revision = "warm"
    latest_ready_revision   = "cold"
    template                = [{ containers = [{ env = [{ name = "DFO_WARM_BEFORE_READY", value = "true" }] }] }]
  }
}

run "record_preflight_before_service_update" {
  command = apply
  override_data {
    target = data.google_storage_bucket_objects.required["documents"]
    values = { bucket_objects = [{ name = "graph-documents-v1/r1/325f56b5eb615c9f1fb07e530cec574a4f1837627157aa8442dd169d37dd9c69.json.gz" }] }
  }
}

run "require_current_pair_when_service_update_failed" {
  command = plan
  override_data {
    target = data.google_storage_bucket_objects.required["documents"]
    values = { bucket_objects = [] }
  }
  expect_failures = [terraform_data.activation[0], check.published_document]
}

run "warn_after_ready_warm_revision" {
  command = plan
  override_data {
    target = data.google_cloud_run_v2_service.live[0]
    values = {
      reconciling             = false
      generation              = "2"
      observed_generation     = "2"
      latest_created_revision = "warm"
      latest_ready_revision   = "warm"
      template                = [{ containers = [{ env = [{ name = "DFO_WARM_BEFORE_READY", value = "true" }] }] }]
    }
  }
  override_data {
    target = data.google_storage_bucket_objects.required["documents"]
    values = { bucket_objects = [] }
  }
  expect_failures = [check.published_document]
}
