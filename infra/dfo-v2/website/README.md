# Isolated website

This root runs the shared website stack in `v2-fin-observatory` as one private service, `dfo-v2-website`, with 1 vCPU and 2 GiB, zero to five instances and request-based CPU. Its database is `website` on `dfo-v2-platform-postgres`, schema-managed by the `dfo-v2-website-migrate` Job. Applying it incurs charges, so obtain approval first.

## What this root leaves out

The root links every stack file except these six, and replaces a seventh:

- `docs_publisher.tf`: no docs corpus publisher. The `dfo-v2-docs-corpus-v2-fin-observatory` bucket exists, empty, and `/docs` answers 500 until an operator copies a corpus version and its `current.json` into it.
- `docs_corpus_alert.tf` and `library_evergreen_alert.tf`: no log metrics, alert policies or uptime check.
- `library_share_check.tf` and `library_share_check_schedule.tf`: no Library share check Job, trigger or alerts.
- `share_migrate_job.tf`: no share migration Job and no access to `dfo-v2-share-import-principal`. The v2 deploy workflow moves neither Job. `share_import_principal_secret_id` stays in env.auto.tfvars only because the stack declares it with no default.
- `token_keys.tf` is replaced by a local file that reads `dfo-v2-token-signing-key`, which ../apis creates, where the stack would create it.

`event_export_enabled` keeps its default of false, so there is no export Job, dataset or key. `sign_in_providers = []` mounts no OAuth client, and with no SES role or Turnstile widget there is no email sign-in either. `posthog_key = ""` sends no telemetry.

## Order

Apply ../foundation, ../platform, ../apis, ../deploy-identity and ../ai first. Pass the platform outputs `psc_service_attachment_uri` and `dns_name` as `TF_VAR_platform_psc_service_attachment_uri` and `TF_VAR_platform_dns_name`. The root builds its own network path to the database on `10.101.1.0/24`, because the stack builds it in main.tf beside the service.

## Access

Only a caller with `roles/run.invoker` on the service reaches it. The members of the `invokers` object in `dfo-v2-apis-principals` get the invoker and viewer roles here too (access.tf), and open it with `gcloud run services proxy dfo-v2-website --region=northamerica-northeast1 --project=v2-fin-observatory`. The runtime account `dfo-v2-website-run@v2-fin-observatory.iam.gserviceaccount.com` invokes the API through the stack's own grant. Its Studio and `/mcp` proxies reach `dfo-v2-ai`, which is public behind its bearer tokens (../ai/README.md, "Public endpoint").

The deployer `dfo-website-deployer` pushes to the `dfo-website` repository this root creates, and the stack grants it the service and the migrate Job. The repository's cleanup policies (access.tf) keep the 10 most recent images and delete tagged images older than 30 days.

## Environment handoff

`scripts/handoff.sh` covers dev and production only, so set these by hand in the `v2` environment of `DevelopmentFinanceObservatory/website`, then check them with `gh variable list --repo DevelopmentFinanceObservatory/website --env v2`. The names are the ones dfo-website's `deploy/README.md` lists on its `v2` branch.

| GitHub name           | Kind   | Value                                                             | Source                                                        |
| --------------------- | ------ | ----------------------------------------------------------------- | ------------------------------------------------------------- |
| `WIF_PROVIDER`        | secret | the `website` entry of `consumer_workload_identity_providers`     | ../deploy-identity output                                     |
| `WIF_SA`              | secret | `dfo-website-deployer@v2-fin-observatory.iam.gserviceaccount.com` | ../deploy-identity output `consumer_service_accounts.website` |
| `REGION`              | var    | `northamerica-northeast1`                                         | `region` in env.auto.tfvars                                   |
| `PROJECT_ID`          | var    | `v2-fin-observatory`                                              | `project_id` in env.auto.tfvars                               |
| `AR_REPO`             | var    | `dfo-website`                                                     | this root's output `artifact_repository`                      |
| `SERVICE_WEBSITE`     | var    | `dfo-v2-website`                                                  | this root's output `service_name`                             |
| `MIGRATE_JOB_WEBSITE` | var    | `dfo-v2-website-migrate`                                          | this root's output `migrate_job_name`                         |

The v2 deploy workflow reads no `SHARE_MIGRATE_JOB_WEBSITE`, `LIBRARY_SHARE_CHECK_JOB_WEBSITE` or `EXPORT_JOB_WEBSITE`, so leave all three unset.

## Checks

Run these without credentials:

```sh
terraform init -backend=false -lockfile=readonly
terraform validate
terraform test
bash tests/v2.sh
```

The tests mock Google resources. `tests/v2.sh` checks the mocked plan: the service is private, has no warm instance, its subnet sits in the v2 block, only the migrate Job exists, and nothing from the left-out files is planned.
