# pipelines — storage and runtime identity for the DFO data pipelines

The GCP footprint the `dfo-pipelines` repo reads and writes.

## Landing bucket

`<project>-pipelines-landing` is the pipelines' landing store: source files as downloaded, prefixed by source and dataset.

## Exports bucket

`<project>-pipelines-exports` is the pipelines' export store: Data Commons import bundles, prefixed by DCP import.

## BigQuery datasets

One dataset per upstream source in format `<source>_<dataset>` e.g. `oecd_dac_crs`. To add a source, append its dataset id to `local.bigquery_datasets` in `infra/stacks/pipelines/main.tf`.

## Runtime service account

`dfo-pipelines` (output `runtime_service_account_email`) is the identity the pipelines run as. It reads and writes both buckets, every dataset and the dcp artifacts bucket, lists every dataset in the project, runs BigQuery jobs and read sessions, and starts the dcp ingestion workflow.

Developers run the pipelines against dev by impersonating it. Terraform sets no IAM policy on the account, so give each developer `roles/iam.serviceAccountTokenCreator` on it by hand. The binding stays until `remove-iam-policy-binding` with the same flags removes it.

```sh
gcloud iam service-accounts add-iam-policy-binding \
  "$(terraform -chdir=infra/dfo-dev/pipelines output -raw runtime_service_account_email)" \
  --project=dev-fin-observatory --member=user:<address> --role=roles/iam.serviceAccountTokenCreator
```

The developer then points Application Default Credentials at it:

```sh
gcloud auth application-default login \
  --impersonate-service-account=dfo-pipelines@dev-fin-observatory.iam.gserviceaccount.com
```
