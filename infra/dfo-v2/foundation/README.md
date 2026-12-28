# Isolated v2 prerequisites

Follow the [approval boundaries](../README.md#approval-boundaries) before granting any resource access. Verify that the same green v2 commit includes both APIs #809 and #810 before the first deploy.

Apply only after approval. Run `terraform init -lockfile=readonly`, `terraform validate` and `terraform plan` here with v2 maintainer access. Keep the existing logging and monitoring APIs enabled. Confirm the deployer from the identity root exists. Check that the generated auth file exclusion in [APIs #809](https://github.com/DevelopmentFinanceObservatory/apis/pull/809) has reached v2 before granting registry access.

The registry writer can publish images in this project. Pin the Data Commons image by digest. Cloud Run permissions belong to the API root. The unused AI deployer and planner identities satisfy shared stack lookups without trusting any external workflow.

The applier account is the IAM database user used by the SQL provider aliases. It has `roles/cloudsql.instanceUser` only. An authorized v2 operator needs permission to impersonate that specific account for the SQL statements. Check access before planning the platform. Keep Terraform state access with the operator. No dev or production applier should receive a grant here.

## Measurement access

The `dfo-v2-memo` log bucket keeps the API's structured Search completion, `/v2` answer and graph swap events for 14 days. The sink starts at creation and leaves existing log retention in place. The `dfo_logs` link exposes these events in the v2 project. Verify default and inherited access on the linked dataset and the original logs before running a sample. Use an approved operator with query execution in v2 and read access on this dataset only. No analyst grant is created by this root. Test one known event, its instance and revision in BigQuery. A missing event blocks measurement.
