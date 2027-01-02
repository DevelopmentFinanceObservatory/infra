# Only Data API statements execute as the IAM database user.
provider "google" {
  alias                       = "sql"
  project                     = "v2-fin-observatory"
  region                      = "northamerica-northeast1"
  impersonate_service_account = "dfo-infra-applier@v2-fin-observatory.iam.gserviceaccount.com"
}
