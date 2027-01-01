# Terraform merges an *_override.tf file into the blocks of the same name. This
# one replaces only `auth_config` of `module "stack"`, to pass the DC API key
# from Secret Manager (dfo.tf), so main.tf stays as `datacommons admin init
# --force` writes it. main.tf must not be edited (dfo.README.md).
module "stack" {
  auth_config = merge(local.auth_config, {
    google_datacommons_api_key = data.google_secret_manager_secret_version.dc_key.secret_data
  })
}

# A module may have one `required_providers` block, and main.tf has it. An
# override replaces only the entries it names, so this raises two floors without
# an edit to main.tf.
# google 6.23.0 added the write-only `password_wo` and `secret_data_wo`, and
# random 3.7.0 the ephemeral `random_password`. dfo_datasets.tf needs them to
# keep the migrator's password out of the state.
terraform {
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 6.23.0"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.7.0"
    }
  }
}
