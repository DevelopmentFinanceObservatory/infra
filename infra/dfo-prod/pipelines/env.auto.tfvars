# Values for this environment that the shared stack code in
# infra/stacks/pipelines declares with no default.
project_id = "prod-fin-observatory"
namespace  = "dfo-prod"
region     = "europe-west1"

# The dcp stack's ingestion_workflow_service_account_email output.
ingestion_workflow_service_account_email = "dfo-prod-dc-ing-wf-sa@prod-fin-observatory.iam.gserviceaccount.com"

# The dcp stack's storage_artifacts_bucket_name output.
ingestion_artifacts_bucket_name = "dfo-prod-dc-artifacts-prod-fin-observatory"
