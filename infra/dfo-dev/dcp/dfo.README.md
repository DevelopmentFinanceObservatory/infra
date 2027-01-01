# dcp overlay — DFO-owned files

`main.tf`, `variables.tf`, `outputs.tf`, `terraform.tfvars`, `backend.tf` and `README.md` are CLI-generated: `datacommons admin init --force` rewrites all six from templates. DFO logic therefore lives in the `dfo*` files, which the CLI never touches. The `.tf` files here are symlinks into `infra/stacks/dcp`.

Never take `backend.tf` from CLI output. The template writes `prefix = "terraform/state/dfo-dev"`, and this stack's state is at `terraform/state/dfo-dev/dcp`. The CLI's version points the stack at an empty state, and Terraform plans to create Spanner, GCS, Cloud Run and everything else from scratch. `scripts/check-destroys.sh` won't catch it, since a plan against empty state is all creates.

- `dfo.tf`: the Gemini key of the DFO prototype app, the Data Commons API key and its guard, the ingestion postprocessing reservation, and the `removed` block that retires the Cloud Run preprocessing job.
- `dfo_datasets.tf` and `dfo_presentation.tf`: the Datasets and Presentation databases on the shared Cloud SQL instance, their migrator users, and the Datasets API's buckets and garbage-collection identity. The serving identity and its access are in the `apis` stack, which grants it CONNECT, so this stack applies first. Schema and table grants belong to dfo-apis's migrations, since the applier cannot grant on objects the migrator owns.
- `dfo_storage.tf`: the Data Commons artifacts bucket, taken out of the upstream module so that it can have lifecycle rules. They leave `ingestion/input/` (uploaded source data) and `ingestion/internal/metadata/` (version metadata the ingestion helper keeps across runs) alone.
- `dfo_override.tf`: a Terraform override file, also the place for provider version floors above the CLI's.
- `dfo.auto.tfvars`: the committed, non-secret config.
- `image.auto.tfvars`: the `datacommons_services_image` pin, written by the dcp repo's deploy workflows. Do not edit it by hand, and put nothing else in it: `.github/CODEOWNERS` leaves it unowned so that the pin PRs merge on their own, and a second variable would merge unreviewed.

`gemini_api_key_retained_secret_ids` lists `dfo-dev-gemini-api-key`, which earlier revisions mount. Empty it once the rollback window for them passes.

## The DC key redirection

The Data Commons API key comes from the hand-made secret `dc-api-key`. `var.auth_google_datacommons_api_key` keeps its `""` default. `dfo_override.tf` replaces only the `auth_config` argument of `module.stack` with the secret's value, so `main.tf` stays byte-identical to CLI output. The module writes the value to a second secret, `dfo-dev-dc-api-key`.

## dcp plans always show a diff

Two resources appear in every plan, and both are expected. `null_resource.search_api_gemini_key` has a `timestamp()` trigger, so it is replaced on every run. The Cloud Run web service shows an in-place update, because that script puts `GEMINI_API_KEY` on the revision out of band and Terraform reconciles it away again each time.

`skip_container_restarts` in `dfo.auto.tfvars` removes a third source, the `FORCE_RESTART=timestamp()` the stack module otherwise stamps on its services on every apply.

## Rotation and seeding

- **Rotation**: add a new version to `dc-api-key`; `:latest` is read on the next apply.
- **Seeding**: the owner makes the secret by hand (`gcloud secrets create` / `versions add`). An empty or missing version fails plan and apply at `dc_key_guard`, so the module cannot blank the live key.

## The database commands

The `just` recipes below touch the dcp database. Terraform grants none of the IAM they need, so grant it by hand before the first run.

| Recipe            | What it does                               | Spanner roles on your principal                             |
| ----------------- | ------------------------------------------ | ----------------------------------------------------------- |
| `just init-db`    | Creates the schema on a brand-new database | `roles/spanner.databaseAdmin`, `roles/spanner.databaseUser` |
| `just migrate-db` | Applies pending Spanner schema migrations  | `roles/spanner.databaseAdmin`, `roles/spanner.databaseUser` |

### init-db on an existing database

`init-db` skips a database whose `Node` table exists. If that check errors, the CLI treats the database as empty and applies the baseline schema under your own credentials. Its first statement, `CREATE TABLE Node`, then fails before any DDL applies.

### Before running migrate-db

1. Take a Spanner backup. Migrations are forward-only and Spanner has no transactional DDL rollback. The CLI asks whether you have taken a backup and does not take one for you.
2. Wait for a `terraform apply` on this stack to finish. These commands read their targets from `terraform output -json`, and a merged PR leaves its apply still in flight.
3. Wait for any ingestion to finish, since `migrate-db` takes the ingestion lock in Spanner and fails while an ingestion has it.

## Ingestion

Ingestions run from the pipelines repository's `*_dc_ingestion` Dagster assets. They use two principals:

- The operator's own credentials upload the import bundle to the bucket named by the `storage_artifacts_bucket_name` output and delete stale objects, which needs `roles/storage.objectUser` on the bucket. Foundation grants it to each member of the principals secret's `ingestion_operators` object, and that object is empty in dev.
- The workflow account starts the workflow through `dcp-tools`, which needs `roles/iam.serviceAccountTokenCreator` for the operator on that account. `docs/development.md` has the grant.

Postprocessing writes to Spanner with BigQuery `EXPORT DATA`, which needs an Enterprise reservation. `dfo.tf` assigns one to the postprocessing service account alone, so the same export run by any other account fails with `requires a reservation with ENTERPRISE edition or higher`. A new assignment can take five minutes to apply to queries.

A permission error during an ingestion names the resource it denied and leaves out the principal. Check the operator for a bucket error and the workflow account for a workflow error.

## Migrator password rotation and recovery

`datasets_migrator_password_version` in `dfo_datasets.tf` and `presentation_migrator_password_version` in `dfo_presentation.tf` each control one password, written to a Secret Manager version and to the Cloud SQL migrator user. To rotate, increment the counter in a PR. After the merge, CI applies the whole dcp stack.

A partial apply can update one of the two and fail on the other, which leaves different passwords. Retrying with the same counter can preserve the mismatch, because Terraform sends a new password only to the resource that failed. To recover, increment the same counter in a PR, and wait for CI to finish applying the whole stack before rerunning the migration job. One fresh password then reaches both.

## Revoking PUBLIC CONNECT is scoped per database

A new Postgres database always grants CONNECT to PUBLIC, and a revoke on `template1` is not inherited. Whoever adds the next tenant database to the shared instance needs their own copy of `google_sql_provision_script.datasets_revoke_public_connect`, scoped to that database. No instance-wide setting does it. The `platform` stack covers `postgres`.

## Governance note

`dc-api-key` is not a Terraform resource, so changes to its IAM (such as `just grant-dc-key`) show no drift. Secret Manager Data Access audit logging is off by default in this project, so reads of the value may not be logged anywhere. Both are expected.

## Orphaned Postgres role: `dfo-dev-dc-srvs-sa@dev-fin-observatory.iam`

The Datasets API once connected as `dfo-dev-dc-srvs-sa`. Terraform dropped that user from state without deleting it (`deletion_policy = "ABANDON"`), so the role stays on the shared instance, unused, until it is dropped by hand. An operator has no `psql` path to this PSC-only instance, so use the Cloud SQL Admin API. Confirm the name first, because the instance is shared:

```sh
gcloud sql users list --instance=dfo-dev-platform-postgres \
  --project=dev-fin-observatory

gcloud sql users delete "dfo-dev-dc-srvs-sa@dev-fin-observatory.iam" \
  --instance=dfo-dev-platform-postgres \
  --project=dev-fin-observatory
```

Cloud SQL names a `CLOUD_IAM_SERVICE_ACCOUNT` user as the account's email without `.gserviceaccount.com`, and any other orphaned IAM user follows the rule. The delete can refuse with "role ... cannot be dropped because some objects depend on it". Then `REASSIGN OWNED BY` to `dfo-dev-datasets-migrator`, which owns the datasets schema, and `DROP OWNED BY` clear the way.
