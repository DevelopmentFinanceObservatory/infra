# pipelines (prod)

Prod's copy of the pipelines stack: the landing and exports buckets, the BigQuery datasets and the runtime service account. The `.tf` files are symlinks to `infra/stacks/pipelines`; `infra/dfo-dev/pipelines/README.md` describes what they build. This directory holds prod's backend, tfvars, and lock file.

Prod runs in `europe-west1`, with the other prod stacks. Dev's pipelines stack is in `northamerica-northeast1`.

## Dagster+ key

Dagster+ Serverless runs outside Google Cloud, so it authenticates as the runtime service account with a key. Mint the key by hand after the first apply, so it never reaches Terraform state, and write it outside the checkout:

```sh
key="$(mktemp -d)/key.json"
gcloud iam service-accounts keys create "$key" \
  --iam-account="$(terraform -chdir=infra/dfo-prod/pipelines output -raw runtime_service_account_email)" \
  --project=prod-fin-observatory
```

Store the output of `base64 < "$key"` as a secret environment variable in Dagster+, then `rm "$key"`. To rotate, mint a new key and update the variable, disable the old key with `gcloud iam service-accounts keys disable`, and delete it with `gcloud iam service-accounts keys delete` once a run succeeds on the new key. Until then, `keys enable` restores the old one.

## Principals secret

The stack reads `dfo-prod-pipelines-principals`, which `scripts/bootstrap-principals.sh` writes. Nobody impersonates the account in prod, so its `runtime_impersonators` object is empty. `infra/dfo-dev/pipelines/README.md` describes the object.
