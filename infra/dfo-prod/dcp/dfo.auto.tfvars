# Committed, non-secret dcp config for prod. The Data Commons API key is secret
# and comes from Secret Manager (dfo.tf, dfo_override.tf). variables.tf keeps
# the upstream CLI's defaults, so every value is set here.
# infra/dfo-dev/dcp/dfo.auto.tfvars has the reasoning behind each.

project_id = "prod-fin-observatory"
namespace  = "dfo-prod"
region     = "europe-west1"

# For the DFO prototype app (dfo.tf). One Gemini key per caller.
search_api_gemini_api_key_secret_id = "dfo-prod-dcp-gemini-api-key"

stateful_deletion_protection  = true
skip_container_restarts       = true
stateless_deletion_protection = true

storage_create_artifacts_bucket = false
storage_artifacts_bucket_name   = "dfo-prod-dc-artifacts-prod-fin-observatory"

enable_redis = false

spanner_create_instance  = true
spanner_processing_units = 1000

datacommons_services_allow_unauthenticated_access = false
datacommons_services_min_instances                = 1
datacommons_services_max_instances                = 2
datacommons_services_cpu                          = "4"
datacommons_services_memory                       = "16G"

ingestion_input_path                = "ingestion/input"
spanner_create_bigquery_reservation = false

# datacommons_services_image is in image.auto.tfvars, which dfo-dcp's deploy
# workflow writes.

datasets_working_bucket_name = "prod-fin-observatory-datasets-working"
datasets_pinned_bucket_name  = "prod-fin-observatory-datasets-pinned"

platform_postgres_instance_name   = "dfo-prod-platform-postgres"
platform_postgres_connection_name = "prod-fin-observatory:europe-west1:dfo-prod-platform-postgres"

datasets_database_name = "datasets"

presentation_database_name = "presentation"
