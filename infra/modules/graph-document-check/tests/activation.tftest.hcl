mock_provider "google" {}

variables {
  release_bucket    = "release"
  catalogue_bucket  = "catalogue"
  warm_before_ready = true
  activation_only   = true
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


run "reject_missing_on_activation" {
  command = plan
  override_data {
    target = data.google_storage_bucket_objects.required["documents"]
    values = { bucket_objects = [] }
  }
  expect_failures = [terraform_data.activation[0], check.published_document]
}

run "enable_when_present" {
  command = apply
  override_data {
    target = data.google_storage_bucket_objects.required["documents"]
    values = { bucket_objects = [{ name = "graph-documents-v1/r1/325f56b5eb615c9f1fb07e530cec574a4f1837627157aa8442dd169d37dd9c69.json.gz" }] }
  }
}

run "warn_only_on_later_drift" {
  command = plan
  override_data {
    target = data.google_storage_bucket_objects.required["documents"]
    values = { bucket_objects = [] }
  }
  expect_failures = [check.published_document]
}

run "new_release_format_requires_another_preflight" {
  command = plan
  variables { formats = { release = 7, catalogue = 8 } }
  override_data {
    target = data.google_storage_bucket_objects.required["documents"]
    values = { bucket_objects = [] }
  }
  expect_failures = [terraform_data.activation[0], check.published_document]
}

run "roll_back_without_documents" {
  command = apply
  variables { warm_before_ready = false }
  assert {
    condition     = length(terraform_data.activation) == 0 && length(data.google_storage_bucket_objects.required) == 2
    error_message = "Rollback must remove the activation and skip the document check."
  }
}

run "use_candidate_formats" {
  command = plan
  variables {
    warm_before_ready = false
    formats           = { release = 11, catalogue = 12 }
  }
  override_data {
    target = data.google_storage_bucket_objects.required["catalogue"]
    values = { bucket_objects = [{ name = "format-12/versions/b1/manifest.json" }] }
  }
  assert {
    condition     = data.google_storage_bucket_object_content.release.name == "format-11/current.json" && data.google_storage_bucket_object_content.catalogue.name == "format-12/current.json" && data.google_storage_bucket_objects.required["catalogue"].prefix == "format-12/versions/b1/manifest.json"
    error_message = "The reader pins must govern every format-specific path."
  }
}
