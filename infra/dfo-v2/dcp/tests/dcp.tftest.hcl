mock_provider "google" {}
mock_provider "google" {
  alias = "sql"
}
# Only Google is mocked. Terraform cannot mock ephemeral random resources.

run "empty_stores" {
  command = plan
  assert {
    condition = (
      output.datacommons_service_name == null &&
      output.spanner_instance_id == "dfo-v2-dc-instance" &&
      output.spanner_database_id == "dfo-v2-dc-db" &&
      google_sql_database.datasets.instance == "dfo-v2-platform-postgres" &&
      google_sql_database.presentation.instance == "dfo-v2-platform-postgres" &&
      google_sql_user.datasets_migrator.name == "dfo-v2-datasets-migrator" &&
      google_sql_user.presentation_migrator.name == "dfo-v2-presentation-migrator" &&
      google_secret_manager_secret.dc_key[0].secret_id == "dfo-v2-dc-api-key"
    )
    error_message = "The bootstrap must target the isolated stores and leave the mixer off."
  }
}

run "serve_approved_snapshot" {
  command = plan
  variables {
    serving = {
      image       = "northamerica-northeast1-docker.pkg.dev/v2-fin-observatory/datacommons/dfo-services-image@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
      key_version = 1
    }
  }
  assert {
    condition = (
      output.datacommons_service_name == "dfo-v2-dc-datacommons-service" &&
      module.serving[0].image == var.serving.image &&
      google_storage_bucket_iam_member.serving[0].role == "roles/storage.objectViewer"
    )
    error_message = "Only the isolated mixer may read its snapshot."
  }
}

run "reject_other_store" {
  command = plan
  variables {
    datasets_pinned_bucket_name = "unrelated-bucket"
  }
  expect_failures = [var.project_id]
}

run "reject_unpinned_mixer" {
  command = plan
  variables {
    serving = {
      image       = "northamerica-northeast1-docker.pkg.dev/v2-fin-observatory/datacommons/dfo-services-image:latest"
      key_version = 1
    }
  }
  expect_failures = [var.serving]
}

run "application_stores_only" {
  command = plan
  variables {
    application_stores_only = true
  }
  assert {
    condition = (
      length(google_project_service.backend) == 0 &&
      length(module.spanner) == 0 &&
      length(module.serving) == 0 &&
      length(google_secret_manager_secret.dc_key) == 0 &&
      length(google_storage_bucket.dc_artifacts) == 0 &&
      length(google_storage_bucket_iam_member.serving) == 0 &&
      output.datacommons_service_name == null &&
      output.spanner_instance_id == null &&
      output.spanner_database_id == null
    )
    error_message = "Replay must omit Data Commons infrastructure."
  }
  assert {
    condition = (
      google_sql_database.datasets.instance == "dfo-v2-platform-postgres" &&
      google_sql_database.presentation.instance == "dfo-v2-platform-postgres" &&
      google_storage_bucket.datasets_working.name == "v2-fin-observatory-datasets-working" &&
      google_storage_bucket.datasets_pinned.name == "v2-fin-observatory-datasets-pinned"
    )
    error_message = "Replay requires both v2 databases and private dataset buckets."
  }
}

run "reject_serving_during_replay" {
  command = plan
  variables {
    application_stores_only = true
    serving = {
      image       = "northamerica-northeast1-docker.pkg.dev/v2-fin-observatory/datacommons/dfo-services-image@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
      key_version = 1
    }
  }
  expect_failures = [var.application_stores_only]
}
