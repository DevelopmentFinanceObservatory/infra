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
      length(local.serving_secrets) == 0 &&
      google_secret_manager_secret.maps_key.secret_id == "dfo-v2-maps-api-key" &&
      google_secret_manager_secret.dc_key.secret_id == "dfo-v2-dc-api-key"
    )
    error_message = "The bootstrap must target the isolated stores and leave the mixer off."
  }
}

run "serve_approved_snapshot" {
  command = plan
  variables {
    serving = {
      image            = "northamerica-northeast1-docker.pkg.dev/v2-fin-observatory/datacommons/dfo-services-image@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
      key_version      = 1
      maps_key_version = 7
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
  assert {
    condition = (
      { for item in local.serving_secrets : item.name => "${item.secret}:${item.version}" } == {
        DC_API_KEY   = "dfo-v2-dc-api-key:1"
        MAPS_API_KEY = "dfo-v2-maps-api-key:7"
      }
    )
    error_message = "The mixer requires separate pinned Data Commons and Maps secrets."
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
      image            = "northamerica-northeast1-docker.pkg.dev/v2-fin-observatory/datacommons/dfo-services-image:latest"
      key_version      = 1
      maps_key_version = 7
    }
  }
  expect_failures = [var.serving]
}

run "reject_invalid_maps_version" {
  command = plan
  variables {
    serving = {
      image            = "northamerica-northeast1-docker.pkg.dev/v2-fin-observatory/datacommons/dfo-services-image@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
      key_version      = 1
      maps_key_version = 0
    }
  }
  expect_failures = [var.serving]
}
