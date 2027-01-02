# Topics reads the members and inputs records with a dedicated bearer in prod.
# The API pins the secret version. The topics-specs Job reads the latest
# version at execution, so rotate between its daily runs.
locals {
  records_principal_count   = var.namespace == "dfo-prod" ? 1 : 0
  records_principal_version = 1

  records_principal_secret_env = {
    for index, version in google_secret_manager_secret_version.records_principal : "RECORDS_PRINCIPAL" => {
      secret_id = google_secret_manager_secret.records_principal[index].secret_id
      version   = version.version
    }
  }
}

ephemeral "random_password" "records_principal" {
  count   = local.records_principal_count
  length  = 48
  special = false
}

resource "google_secret_manager_secret" "records_principal" {
  count     = local.records_principal_count
  secret_id = "${var.namespace}-records-principal"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "records_principal" {
  count                  = local.records_principal_count
  secret                 = google_secret_manager_secret.records_principal[count.index].id
  secret_data_wo         = ephemeral.random_password.records_principal[count.index].result
  secret_data_wo_version = local.records_principal_version

  lifecycle {
    create_before_destroy = true
  }
}
