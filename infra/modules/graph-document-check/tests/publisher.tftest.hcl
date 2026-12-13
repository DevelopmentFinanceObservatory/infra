mock_provider "google" {}
variables {
  release_bucket    = "release"
  catalogue_bucket  = "catalogue"
  warm_before_ready = true
  activation_only   = true
  publisher_variant = "un"
}

override_data {
  target = data.google_storage_bucket_object_content.release
  values = { content = "{\"release_id\": \"r1\"}" }
}
override_data {
  target = data.google_storage_bucket_object_content.catalogue
  values = { content = "{\"build_id\": \"b1\"}" }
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
  target = data.google_storage_bucket_objects.reference[0]
  values = { bucket_objects = [{ name = "graph-documents-v1/refs/r1/b1/un.json" }] }
}
override_data {
  target = data.google_storage_bucket_object_content.reference[0]
  values = { content = "{\"document\": \"graph-documents-v1/r1/publisher-key.json.gz\"}" }
}
override_data {
  target = data.google_storage_bucket_objects.required["documents"]
  values = { bucket_objects = [{ name = "graph-documents-v1/r1/publisher-key.json.gz" }] }
}

run "cannot_activate_without_reference" {
  command = plan
  override_data {
    target = data.google_storage_bucket_objects.reference[0]
    values = { bucket_objects = [] }
  }
  expect_failures = [terraform_data.activation[0], check.published_document]
}

run "wrong_release_is_rejected" {
  command = plan
  override_data {
    target = data.google_storage_bucket_object_content.reference[0]
    values = { content = "{\"document\": \"graph-documents-v1/other/publisher-key.json.gz\"}" }
  }
  expect_failures = [terraform_data.activation[0], check.published_document]
}

run "follow_publisher_key_without_cloud_run" {
  command = apply
  assert {
    condition     = length(data.google_cloud_run_v2_service.live) == 0 && data.google_storage_bucket_objects.required["documents"].prefix == "graph-documents-v1/r1/publisher-key.json.gz"
    error_message = "Use the publisher key independently of revision or traffic state."
  }
}

run "drift_after_activation_is_advisory" {
  command = plan
  override_data {
    target = data.google_storage_bucket_objects.reference[0]
    values = { bucket_objects = [] }
  }
  expect_failures = [check.published_document]
}

run "switch_variant_requires_new_preflight" {
  command = plan
  variables { publisher_variant = "base" }
  expect_failures = [terraform_data.activation[0], check.published_document]
}
