# Committed, non-secret dcp config. The Data Commons API key is secret and comes
# from Secret Manager (dfo.tf, dfo_override.tf). *.auto.tfvars outranks
# terraform.tfvars, so a stale local terraform.tfvars never shadows these
# values.

project_id = "dev-fin-observatory"
namespace  = "dfo-dev"
region     = "northamerica-northeast1"

# For the DFO prototype app (dfo.tf). One Gemini key per caller.
search_api_gemini_api_key_secret_id = "dfo-dev-dcp-gemini-api-key"
# Revisions from before the key split still mount this shared key, so the
# serving SA keeps access until the rollback window passes.
gemini_api_key_retained_secret_ids = ["dfo-dev-gemini-api-key"]

# In the upstream module this covers the Spanner database and the artifacts
# bucket's force_destroy. It does not cover the Spanner instance, an empty or
# replaced bucket, the BigQuery reservation, or the secrets:
# scripts/check-destroys.sh guards those in CI. Set it to false only for a
# deliberate teardown.
stateful_deletion_protection = true

# Skips the module's FORCE_RESTART timestamp, which shows as a change on every
# plan. An image-pin change still deploys a new revision.
skip_container_restarts = true

stateless_deletion_protection = false

# dfo_storage.tf declares the artifacts bucket, so that it can have lifecycle
# rules, which the upstream module has no input for.
storage_create_artifacts_bucket = false
storage_artifacts_bucket_name   = "dfo-dev-dc-artifacts-dev-fin-observatory"

# Before turning this on, confirm what the stack module creates for Redis.
# Classic Memorystore provisions a private services access connection, which may
# need roles/servicenetworking.networksAdmin on the applier, and foundation does
# not grant it.
enable_redis = false

spanner_create_instance = true

# 1000 is one node, and a change needs no downtime. Dev idles at 100 to save
# cost. Raise it to 1000 by hand for an ingestion and lower it afterwards. Any
# dcp apply, including an image pin, resets it to 100.
spanner_processing_units = 100

# Only our own identities may call the service: the apis stack grants
# roles/run.invoker to each caller (infra/stacks/apis/dcp_access.tf, and
# infra/dfo-dev/apis/eval_reader.tf), and the callers send a Google ID token in
# X-Serverless-Authorization. Browsers cannot, so the Data Commons web UI and
# /prototype are not public. DCP still creates its Maps key, because the
# services image exits at start without MAPS_API_KEY.
datacommons_services_allow_unauthenticated_access = false

# One instance stays warm because users would see a cold start. The upstream
# module has no cpu_idle input, so the instance bills full CPU and memory
# continuously, and the cpu and memory values below are the cost lever.
datacommons_services_min_instances = 1
datacommons_services_max_instances = 1
datacommons_services_cpu           = "2"
datacommons_services_memory        = "8G"

ingestion_input_path = "ingestion/input"

# Carries the fix for preprocessing 429s on imports with many files
# (datacommonsorg/import#846). Remove when dcp_version moves past 1.1.7.
ingestion_preprocessing_job_image = "gcr.io/datcom-ci/datacommons-data:2c9e6b3"

# Off because the module's reservation takes every query in the project, and the
# origin catalogue's bursts billed about 80 slot-hours a day on it.
# infra/stacks/dcp/dfo.tf declares one that only ingestion postprocessing uses.
spanner_create_bigquery_reservation = false

# datacommons_services_image is in image.auto.tfvars, which dfo-dcp's deploy
# workflow writes and CODEOWNERS leaves out, so that its pin pull requests can
# auto-merge.

# Bucket names are unique across all of GCP, hence the project id prefix.
datasets_working_bucket_name = "dev-fin-observatory-datasets-working"
datasets_pinned_bucket_name  = "dev-fin-observatory-datasets-pinned"

# Copied from the `platform` stack's outputs, not read through
# terraform_remote_state, so that this stack's plan never depends on platform
# having applied.
platform_postgres_instance_name   = "dfo-dev-platform-postgres"
platform_postgres_connection_name = "dev-fin-observatory:northamerica-northeast1:dfo-dev-platform-postgres"

datasets_database_name = "datasets"

# =============================================================================
# Presentation API (dfo_presentation.tf)
# =============================================================================
# Same shared Cloud SQL instance as the Datasets API above
# (platform_postgres_instance_name / platform_postgres_connection_name), a
# separate database rather than a second schema inside `datasets`.
presentation_database_name = "presentation"
