mock_provider "google" {
  mock_data "google_service_account" {
    defaults = {
      email = "dfo-infra-applier@v2-fin-observatory.iam.gserviceaccount.com"
    }
  }
}

run "private_v2_postgres" {
  command = plan

  assert {
    condition = (
      google_sql_database_instance.platform.project == "v2-fin-observatory" &&
      google_sql_database_instance.platform.region == "northamerica-northeast1" &&
      output.instance_name == "dfo-v2-platform-postgres" &&
      data.google_service_account.applier.account_id == "dfo-infra-applier@v2-fin-observatory.iam.gserviceaccount.com"
    )
    error_message = "Keep the server and its provisioning identity inside the isolated project."
  }

  assert {
    condition = (
      !google_sql_database_instance.platform.settings[0].ip_configuration[0].ipv4_enabled &&
      google_sql_database_instance.platform.settings[0].ip_configuration[0].ssl_mode == "ENCRYPTED_ONLY" &&
      one(google_sql_database_instance.platform.settings[0].ip_configuration[0].psc_config).psc_enabled &&
      toset(one(google_sql_database_instance.platform.settings[0].ip_configuration[0].psc_config).allowed_consumer_projects) == toset(["v2-fin-observatory"])
    )
    error_message = "Only v2 Private Service Connect clients may reach the database."
  }

  assert {
    condition = (
      google_sql_database_instance.platform.database_version == "POSTGRES_18" &&
      google_sql_database_instance.platform.settings[0].tier == "db-custom-2-7680" &&
      anytrue([for flag in google_sql_database_instance.platform.settings[0].database_flags : flag.name == "max_connections" && flag.value == "300"])
    )
    error_message = "The Step 1 comparison needs the same database tier and connection budget."
  }
}

mock_provider "google" {
  alias = "sql"
}
