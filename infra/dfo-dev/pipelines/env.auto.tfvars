# Values for this environment that the shared stack code in
# infra/stacks/pipelines declares with no default.
project_id = "dev-fin-observatory"
namespace  = "dfo-dev"
region     = "northamerica-northeast1"

# The dcp stack's ingestion_workflow_service_account_email output.
ingestion_workflow_service_account_email = "dfo-dev-dc-ing-wf-sa@dev-fin-observatory.iam.gserviceaccount.com"

# The dcp stack's storage_artifacts_bucket_name output.
ingestion_artifacts_bucket_name = "dfo-dev-dc-artifacts-dev-fin-observatory"
