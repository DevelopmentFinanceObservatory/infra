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

Store the output of `base64 < "$key"` as a secret environment variable in Dagster+, then `rm "$key"`. Google's clients read a key only from a file, so the pipelines' Dagster+ deployment writes the variable to one and sets `GOOGLE_APPLICATION_CREDENTIALS` to it before any client starts. To rotate, mint a new key, update the variable, and disable the old key with `gcloud iam service-accounts keys disable`. Delete the old key with `gcloud iam service-accounts keys delete` once a run that starts after the disable succeeds. Until then, `keys enable` restores it.

## Principals secret

The stack reads `dfo-prod-pipelines-principals`, which "Writing the secret" in `infra/modules/principals-secret/README.md` describes creating with `scripts/bootstrap-principals.sh prod-fin-observatory dfo-prod-pipelines-principals FILE`. Nobody impersonates the account in prod, so the file holds `{"runtime_impersonators": {}}`. Change its members with `scripts/bootstrap-principals.sh edit prod-fin-observatory dfo-prod-pipelines-principals`, then dispatch the apply with `--ref main` and `stack=pipelines`. Plan fails while the secret does not exist. "Adding a developer" in `infra/dfo-dev/pipelines/README.md` describes the object.
