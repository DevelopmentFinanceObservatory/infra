# dcp, prod

The prod root for the Data Commons stack. Every `.tf` file here is a symlink into `infra/stacks/dcp`, and `infra/dfo-dev/dcp/dfo.README.md` documents that code. This directory has the backend, the lock file and the prod values: `dfo.auto.tfvars` and `image.auto.tfvars`, which dfo-dcp's `deploy-prod.yml` writes through a pin PR from `deploy/dcp-prod`.

## Apply order

Apply after `foundation` and `platform`, whose Cloud SQL instance has this stack's two databases, and before `apis`, which reads this stack's outputs and grants its runtime user CONNECT on those databases.

## Hand-made prerequisites

- Secret Manager secret `dc-api-key` with a non-empty version, the Data Commons API key. Plan fails without it.
- Secret Manager secret `dfo-prod-dcp-gemini-api-key`, the Gemini key the DFO prototype app reads, with a version from `gen-lang-client-0530528735`, the AI Studio project that has all four prod Gemini keys. Plan fails until the secret exists.

## Reaching the service

`dfo-prod-dc-datacommons-service` grants `roles/run.invoker` only to the identities in `infra/stacks/apis/dcp_access.tf`, so a browser or an MCP client gets 403 at its URL. A person with invoke rights on the project reaches the web UI, `/prototype` and `/mcp` through a local proxy:

```
gcloud run services proxy dfo-prod-dc-datacommons-service --region europe-west1 --project prod-fin-observatory
```

If a caller breaks after an apply, this command admits every caller until you remove the binding:

```
gcloud run services add-iam-policy-binding dfo-prod-dc-datacommons-service --region europe-west1 --project prod-fin-observatory --member=allUsers --role=roles/run.invoker
```

Terraform ignores that binding, so remove it with `remove-iam-policy-binding` and the same arguments once the caller has its grant.

## Retired preprocessing job

The stack module no longer declares the Cloud Run job `dfo-prod-dc-ingestion-preprocessing-job`. Prod state had it with `deletion_protection = true`, which blocks a Terraform destroy, so the `removed` block in `dfo.tf` makes Terraform forget it. Once an apply has run with that block, delete the job:

```sh
gcloud run jobs delete dfo-prod-dc-ingestion-preprocessing-job --project=prod-fin-observatory --region=europe-west1
```
