mock_provider "google" {}

variables {
  release_bucket    = "release"
  catalogue_bucket  = "catalogue"
  warm_before_ready = false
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

run "producers_can_bootstrap_without_documents" {
  command = plan
  assert {
    condition     = length(data.google_storage_bucket_objects.required) == 2
    error_message = "Only the published manifests are required while readiness is off."
  }
}

run "dangling_release_pointer" {
  command = plan
  override_data {
    target = data.google_storage_bucket_objects.required["release"]
    values = { bucket_objects = [] }
  }
  expect_failures = [data.google_storage_bucket_objects.required["release"]]
}

run "previous_pair_does_not_enable_warm_startup" {
  command = plan
  variables { warm_before_ready = true }
  override_data {
    target = data.google_storage_bucket_objects.required["documents"]
    values = { bucket_objects = [{ name = "graph-documents-v1/r1/old.json.gz" }] }
  }
  expect_failures = [data.google_storage_bucket_objects.required["documents"]]
}

run "current_pair_enables_warm_startup" {
  command = plan
  variables { warm_before_ready = true }
  override_data {
    target = data.google_storage_bucket_objects.required["documents"]
    values = { bucket_objects = [{ name = "graph-documents-v1/r1/325f56b5eb615c9f1fb07e530cec574a4f1837627157aa8442dd169d37dd9c69.json.gz" }] }
  }
}

run "dangling_catalogue_pointer" {
  command = plan
  override_data {
    target = data.google_storage_bucket_objects.required["catalogue"]
    values = { bucket_objects = [] }
  }
  expect_failures = [data.google_storage_bucket_objects.required["catalogue"]]
}
