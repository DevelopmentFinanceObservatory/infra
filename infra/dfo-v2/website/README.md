# Isolated website

This root runs the shared website stack in `v2-fin-observatory` as one private service, `dfo-v2-website`, with 1 vCPU and 2 GiB, zero to five instances and request-based CPU. Its database is `website` on `dfo-v2-platform-postgres`, schema-managed by the `dfo-v2-website-migrate` Job. Applying it incurs charges, so obtain approval first.

## What this root leaves out

The root links every stack file except these four, and replaces a fifth:

- `docs_publisher.tf`: no docs corpus publisher. The `dfo-v2-docs-corpus-v2-fin-observatory` bucket exists, empty, and `/docs` answers 500 until an operator copies a corpus version and its `current.json` into it.
- `docs_corpus_alert.tf` and `library_evergreen_alert.tf`: no log metrics, alert policies or uptime check.
- `library_share_check_schedule.tf`: no daily trigger or alerts. The `dfo-v2-website-library-share-check` Job stays, because the website deploy workflow moves it to each new image, and runs only by hand.
- `token_keys.tf` is replaced by a local file that reads `dfo-v2-token-signing-key`, which ../apis creates, where the stack would create it.

`event_export_enabled` keeps its default of false, so there is no export Job, dataset or key. `sign_in_providers = []` mounts no OAuth client, and with no SES role or Turnstile widget there is no email sign-in either. `posthog_key = ""` sends no telemetry.

## Order

Apply ../foundation, ../platform, ../apis, ../deploy-identity and ../ai first. Pass the platform outputs `psc_service_attachment_uri` and `dns_name` as `TF_VAR_platform_psc_service_attachment_uri` and `TF_VAR_platform_dns_name`. The root builds its own network path to the database on `10.101.1.0/24`, because the stack builds it in main.tf beside the service.

## Access

Only a caller with `roles/run.invoker` on the service reaches it. The members of the `invokers` object in `dfo-v2-apis-principals` get the invoker and viewer roles here too (access.tf), and open it with `gcloud run services proxy dfo-v2-website --region=northamerica-northeast1 --project=v2-fin-observatory`. The runtime account `dfo-v2-website-run@v2-fin-observatory.iam.gserviceaccount.com` invokes the API through the stack's own grant. Its Studio proxy sends the studio bearer token to `dfo-v2-ai` but no Google ID token, so Studio calls through this website fail at the private ai service.

The deployer `dfo-website-deployer` pushes to the `dfo-website` repository this root creates, and the stack grants it the service and Jobs.

## Checks

Run these without credentials:

```sh
terraform init -backend=false -lockfile=readonly
terraform validate
terraform test
bash tests/v2.sh
```

The tests mock Google resources. `tests/v2.sh` checks the mocked plan: the service is private, has no warm instance, its subnet sits in the v2 block, only the three Jobs exist, and nothing from the left-out files is planned.
