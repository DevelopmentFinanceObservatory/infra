# pipelines — storage and runtime identity for the DFO data pipelines

The GCP footprint the `dfo-pipelines` repo reads and writes.

## Landing bucket

`<project>-pipelines-landing` is the pipelines' landing store: source files as downloaded, prefixed by source and dataset.

## Exports bucket

`<project>-pipelines-exports` is the pipelines' export store: Data Commons import bundles, prefixed by DCP import.

## BigQuery datasets

One dataset per upstream source in format `<source>_<dataset>` e.g. `oecd_dac_crs`. To add a source, append its dataset id to `local.bigquery_datasets` in `infra/stacks/pipelines/main.tf`.

## Runtime service account

`dfo-pipelines` (output `runtime_service_account_email`) is the identity the pipelines run as. It reads and writes both buckets, every dataset and the dcp artifacts bucket, reads both buckets' metadata, runs BigQuery jobs and read sessions, and starts the dcp ingestion workflow. It also holds `roles/iam.serviceAccountTokenCreator` on itself, so dcp-tools can mint a scoped token by impersonating it.

### Adding a developer

Developers run the pipelines against dev by impersonating the account. Each one needs an entry in the `runtime_impersonators` object of the `<namespace>-pipelines-principals` secret (`dfo-dev-pipelines-principals` here, `dfo-prod-pipelines-principals` in prod), which grants `roles/iam.serviceAccountTokenCreator` on the account as `google_service_account_iam_member.runtime_impersonator` in `main.tf`. Each environment needs the secret, and plan fails while it does not exist. Create it with `scripts/bootstrap-principals.sh dev-fin-observatory dfo-dev-pipelines-principals FILE`, as "Writing the secret" in [`infra/modules/principals-secret/README.md`](../../modules/principals-secret/README.md) describes. The object takes `user:` and `group:` members only. Label each entry by role, such as `dev-1` or `devs`, since labels appear in plan output and public plan comments:

```json
{
  "runtime_impersonators": {
    "dev-1": "user:dev1@example.org",
    "devs": "group:devs@example.org"
  }
}
```

Add the entry with `scripts/bootstrap-principals.sh edit dev-fin-observatory dfo-dev-pipelines-principals`, then dispatch the apply with `--ref dev` and `stack=pipelines`, as "Writing the secret" in [`infra/modules/principals-secret/README.md`](../../modules/principals-secret/README.md) describes. The developer then points Application Default Credentials at the account:

```sh
gcloud auth application-default login \
  --impersonate-service-account=dfo-pipelines@dev-fin-observatory.iam.gserviceaccount.com
```
