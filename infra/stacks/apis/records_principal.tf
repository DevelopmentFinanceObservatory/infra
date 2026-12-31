# A bearer value the topics-specs Job mounts in prod. The API admits that Job by
# its service account and the `records` grant (principal_accounts.tf) and does
# not mount this secret. The Job reads the latest version at execution, so rotate
# between its daily runs.
locals {
  records_principal_count   = var.namespace == "dfo-prod" ? 1 : 0
  records_principal_version = 1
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
