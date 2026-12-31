# apis, prod

The prod root for the apis stack. Every `.tf` file here is a symlink into `infra/stacks/apis`, and `infra/dfo-dev/apis/README.md` documents that code. This directory holds the backend, the lock file, and the prod values in `env.auto.tfvars`.

## Apply order

Apply after `foundation`, `platform`, and `dcp`. Each commented line in `env.auto.tfvars` names the output it comes from: `datacommons_service_url` from `dcp`, and `psc_service_attachment_uri` and `dns_name` from `platform`. Uncomment them and copy the values in before the first plan, which fails with "No value for required variable" until they are set. The other cross-stack values follow from the namespace and are already filled in. `google_sql_provision_script.runtime_connect` grants CONNECT on databases `dcp` creates, so it fails if `dcp` has not applied. `platform`'s `allowed_consumer_projects` must list `prod-fin-observatory` for the PSC endpoint in `network.tf` to connect.

This stack creates `dfo-prod-caller-principal` and `dfo-prod-caller-hmac-key`, which the `ai` and `website` services mount, so it applies before them. The caller HMAC key replaced the `website` stack's `dfo-prod-website-caller-hmac-key`. The new key is a fresh value, so every visitor's `ip:` caller id changes once on the first apply that carries it. A rotation (a bump of `caller_hmac_key_version`) changes them again, and the website keeps the old key until it takes a new revision; "Caller HMAC key" in `infra/dfo-dev/apis/README.md` gives the steps, which here name `dfo-prod-website` and `--region europe-west1`.

It also creates `dfo-prod-search-query-hmac-key`, which only the `dfo-prod-apis` service mounts ("Search query HMAC key" in `infra/dfo-dev/apis/README.md`).

It also creates `dfo-prod-verify-principal` for the replay Job and `dfo-prod-records-principal` for the Topics specs Job. Apply this stack before `telemetry`, which grants each Job access to its secret.

It also creates `dfo-prod-share-import-principal`, which the `website` stack's share migration Job reads, so it applies before `website` for that secret too. The secret goes with that Job ("Share import principal" in `infra/dfo-dev/apis/README.md`).

## Hand-made prerequisites

- Secret Manager secrets `dfo-prod-apis-gemini-api-key` (the service's key, `data.google_secret_manager_secret.gemini` in `main.tf`) and `dfo-prod-search-catalogue-gemini-api-key` (the search catalogue Job's key, `data.google_secret_manager_secret.search_catalogue_gemini` in `search_catalogue.tf`). Each holds its caller's own key. Every prod Gemini key comes from one AI Studio project on the DFO billing account, `gen-lang-client-0530528735`, so the keys share that project's rate limits and the billing export shows their spend as one line. Cloud Monitoring's `serviceruntime.googleapis.com/api/request_count`, grouped by `credential_id`, splits requests by key. The data sources fail plan while a secret does not exist, and a secret with no version fails the revision or the Job run at apply.
- The `dfo-prod-apis-principals` secret, which "Writing the secret" in `infra/modules/principals-secret/README.md` describes creating with `scripts/bootstrap-principals.sh prod-fin-observatory dfo-prod-apis-principals FILE`. Change its members with `scripts/bootstrap-principals.sh edit prod-fin-observatory dfo-prod-apis-principals`. Then dispatch the apply with `--ref main` and `stack=apis`. Plan fails while the secret does not exist.
- The `dfo-apis-deployer` service account, created by `foundation`.
- The Cloud Monitoring Slack channel `one-data-platform-alerts`, as "Alerts" describes. Plan fails while it does not exist.
- Values for `dfo-prod-dc-workshop-passcode`, `dfo-prod-dc-workshop-dfo-api-key` and `dfo-prod-dc-workshop-gemini-api-key`, which `dc_workshop.tf` creates with no version. Add each with `gcloud secrets versions add <secret> --project prod-fin-observatory --data-file=-` after the apply and before the workshop backend's first deploy. Gemini sets request and token limits per Google Cloud project, so the key's project sets the workshop's quota: a key from a project the workshop alone uses bounds its spend, with limits set on that project's Generative Language API quotas page in the Google Cloud console, and a key from a shared project shares that project's quota. The backend's images push to the `dc-workshop` Artifact Registry repository, which `dc_workshop.tf` also creates. The backend is the Cloud Run service `dc-workshop-backend`, deployed with `just deploy-backend` from the `DevelopmentFinanceObservatory/dc-workshop` repository, and runs as `dfo-prod-dc-workshop` ("Data Commons workshop backend" in `infra/dfo-dev/apis/README.md`).

## Handoff

`scripts/handoff.sh dfo-prod apis` sets every variable and secret dfo-apis's `production` GitHub Environment reads: the project, region and registry from `foundation`, the WIF secrets from `foundation`, and the service, worker and job names from this stack's outputs (`service_name`, `datasets_worker_service_name`, `datasets_migrate_job_name`, `datasets_maintenance_job_name`, `presentation_migrate_job_name`, `origin_catalogue_job_name`, `origin_catalogue_candidate_job_name`, `graph_release_job_name`, `search_catalogue_job_name`). `deploy_values` in `scripts/deploy-targets.sh` maps each name to its output.

## Alerts

Every alert policy in the stack notifies `one-data-platform-alerts`, a Cloud Monitoring Slack channel that posts to the private Slack channel #one-data-platform-alerts. `env.auto.tfvars` names it in `alert_notification_channel`, and the `website` and `telemetry` stacks name the same channel. Slack needs an OAuth grant, so the channel is made by hand in the console and Terraform only looks it up. In Slack, invite the Google Cloud Monitoring app to #one-data-platform-alerts. In the Google Cloud console for `prod-fin-observatory`, open Monitoring, Alerting, Edit notification channels, add a Slack channel, authorise the workspace, pick #one-data-platform-alerts, and set the display name to `one-data-platform-alerts`. Plan fails in all three stacks until the channel exists, and while two channels share the name. `search_alert.tf`'s policy, `Search failing on the apis service`, opens when `dfo-prod-apis` logs three or more engine infrastructure errors, or answers three or more 5xx on `/api/search/resolve`, in 5 minutes. Two more policies in that file open on one line each: `withholding_failed`, an answer that could not be rebuilt without withdrawn figures, and `withdrawn_datasets_stale`, a service that cannot read which datasets are withdrawn. "Alert notifications", "Search failure alert" and "Withheld figures alerts" in `infra/dfo-dev/apis/README.md` describe the lookup, the signals and the thresholds.

## Client-call metric

`client_calls.tf` declares `dfo-prod-client-calls`, the same log-based metric as dev's. `infra/dfo-dev/apis/README.md` describes it.

## Caller authentication

`env.auto.tfvars` sets `allow_unauthenticated = false`, so the service refuses anonymous callers. The prod `website` and `ai` stacks grant their own runtime service accounts `roles/run.invoker` on `dfo-prod-apis`, and the `telemetry` stack grants it to `dfo-prod-analytics-replay`, the replay Job's account, and `dfo-prod-analytics-topic-specs`, the topics specs Job's account, while `analytics_jobs_enabled` is on. Prod has no eval reader. `dcp_access.tf` grants `roles/run.invoker` on `dfo-prod-dc-datacommons-service` to the apis runtime account, the datasets worker, the origin catalogue, graph release and search catalogue jobs, and `dfo-prod-dc-workshop`, the Data Commons workshop backend's account. `infra/dfo-prod/dcp/dfo.auto.tfvars` sets `datacommons_services_allow_unauthenticated_access = false`, so the Data Commons service is private. "Caller authentication" in `infra/dfo-dev/apis/README.md` describes the token each caller sends and how to add a caller. A person reaches the service through a local proxy that attaches their own token, which needs a project role that carries `run.routes.invoke`. In prod, `roles/editor` is held only by service accounts, so only `roles/owner` holders reach the service this way. A person who needs access otherwise needs a `user:` or `group:` entry in the `invokers` object of `dfo-prod-apis-principals`, which keeps the address out of the repository. "Adding a developer" in `infra/dfo-dev/apis/README.md` shows the entry, and "Writing the secret" in `infra/modules/principals-secret/README.md` gives the write and the apply, with `prod-fin-observatory`, `--ref main` and `stack=apis`. The apply grants each member `roles/run.invoker` and `roles/run.viewer` on the service.

The proxy command:

```bash
gcloud run services proxy dfo-prod-apis --region europe-west1 --project prod-fin-observatory --port 8083
```

If `allow_unauthenticated = false` cuts off a caller, restore public access by hand:

```bash
gcloud run services add-iam-policy-binding dfo-prod-apis --region europe-west1 --project prod-fin-observatory --member=allUsers --role=roles/run.invoker
```

The stack's IAM grants are additive `google_cloud_run_v2_service_iam_member` resources, so the next apply neither removes the manual binding nor reports it, and Terraform cannot see an `allUsers` binding made by hand. Remove it with `remove-iam-policy-binding` and the same arguments once the caller is fixed. The removal takes about two minutes to take effect. Setting `allow_unauthenticated = true` in `env.auto.tfvars` instead makes Terraform own the binding.

## Visitor token verification

Publish the environment's public ES256 JWKS out of band to `dfo-prod-token-verify-keys`. Set `token_verify_keys_version` to its numeric version. The API runtime reads `/var/run/dfo-tokens/verify-keys.json` with issuer `https://dfo-prod.tokens.developmentfinance.org` and audience `api.developmentfinance.org`. Keep the old public key in the JWKS during signing key rotation until old tokens expire and any revision that signed them has stopped. Use a distinct key pair and `kid` in each environment.

## Workload grants

The API admits a first-party caller by its service account alone. `datasets_service_token_audience` is the API's bare Cloud Run origin, for which each caller mints a Google ID token, and callers send that token as `x-dfo-service-token`. `principal_accounts.tf` derives the accounts that hold each grant from the namespace and renders them as `DATASETS_PRINCIPAL_ACCOUNTS` on every container that runs the application image. The API does not start on Cloud Run without the audience and at least one account with a grant other than `records`.

Here the website holds `pin`, `refresh` and `component_accounts`, the ai service `publish` and `refresh`, `dfo-prod-analytics-replay` `verify`, and `dfo-prod-analytics-topic-specs` `records`.

`dfo-prod-records-principal` and `dfo-prod-verify-principal` are mounted by those two Jobs and not by the API. Rotate the first by incrementing `records_principal_version` outside the topics Job's daily 08:00 UTC execution window.

`scripts/apis-settings-parity.test.sh` fails unless the audience equals the URL that the ai and website roots call the API at. Request logs carry `service_account` and `principal_grants` for each first-party call.

## Component writes and rollback

The API serves every `/v2` route group on each start, and component writes are always on. Component takedown, the five-minute `recover` schedule and the daily `reconcile-slot-holds` schedule are always on with them, and none has a switch. The plan fails without `token_verify_keys_version`, `datasets_takedown_image` and `datasets_takedown_operators`, and here without `datasets_edge_purge_token_version` and `datasets_edge_purge_zone_id`.

`component_rollout.tf` renders the two `/v2` settings the application reads: `DFO_TAKEDOWN_COMPONENTS`, which is always `true`, and `DFO_V2_DAILY_LIMIT_SCALE`, from `v2_daily_limit_scale`. The API service, the worker and every apis Job that runs the application image carry both, and `scripts/apis-settings-parity.test.sh` checks that they agree.

This stack holds none of the settings that an apis image serving `/api` reads, so a rollback to such an image serves no `/v2` route and admits no first-party caller. Before a rollback to any earlier image, run the compatibility check that dfo-apis's `deploy/README.md` describes under "Roll back". Never clear a fence or withdrawal to pass it. Drain pending and running `component_pass` operations before rolling worker code back past the component pass runner.

`dfo_cors_origins` lists the website's origin. The site's pages post to `/v2/search/resolve` and `/v2/datasets/{id}/versions` through its `/v2` gateway, which forwards the browser's `Origin`, and the API refuses a `/v2` POST from an `Origin` the list lacks. The same list is the CORS allow-list the API's middleware answers every mounted surface with, so each origin on it can call every surface from a browser, not only `/v2`. `scripts/apis-settings-parity.test.sh` fails any apis tfvars file whose list lacks its environment's website origin.

### Operator inputs

`env.auto.tfvars` holds these five values, which the owner supplies. While one is unset the plan fails with a message that names it.

| Variable | Value |
| --- | --- |
| `token_verify_keys_version` | The published numeric version of `dfo-prod-token-verify-keys`, the public ES256 key set |
| `datasets_takedown_image` | A dfo-apis image by digest that has the takedown commands, to create the takedown Job on |
| `datasets_takedown_operators` | The `group:` or `user:` members who may run the takedown Job |
| `datasets_edge_purge_token_version` | The published numeric version of `dfo-prod-cloudflare-datasets-purge` |
| `datasets_edge_purge_zone_id` | The Cloudflare zone ID in the production edge stack |

## Search query parser

`dfo-prod-search-parser` reads raw_text search queries for the API with the model that dev and v2 run, at the same size: one to two instances with four CPUs and 2 GiB each, billed by request, with one kept warm. `infra/dfo-dev/apis/README.md` describes the service. The warm instance costs about $39 in a month without a question at Google's list prices. A slow or failed read falls back to Gemini, and so does every read while the service is not declared. The service reads the questions of `/api` and `/v2` alike.

Bring it up in an edit of its own. The API takes the service's URL, so an apply in which the service fails to start leaves the API as it was.

1. `parser_service` in `env.auto.tfvars` has `model` alone, which declares the `search-parser` repository and no service. Any apply creates the repository.
2. Copy the image that v2 runs, as an operator with `roles/artifactregistry.reader` on v2's repository and `roles/artifactregistry.writer` on production's. The last command must print the digest that the first one prints:

   ```sh
   DIGEST=$(grep -o 'parser-serve@sha256:[0-9a-f]*' infra/dfo-v2/apis/env.auto.tfvars | cut -d@ -f2); echo "$DIGEST"
   gcloud auth configure-docker northamerica-northeast1-docker.pkg.dev,europe-west1-docker.pkg.dev
   docker buildx imagetools create \
     -t europe-west1-docker.pkg.dev/prod-fin-observatory/search-parser/parser-serve:exp9-D-all-Q8_0 \
     "northamerica-northeast1-docker.pkg.dev/v2-fin-observatory/search-parser/parser-serve@$DIGEST"
   docker buildx imagetools inspect \
     europe-west1-docker.pkg.dev/prod-fin-observatory/search-parser/parser-serve:exp9-D-all-Q8_0
   ```

3. Add `image` to `parser_service` in `env.auto.tfvars`: `europe-west1-docker.pkg.dev/prod-fin-observatory/search-parser/parser-serve@` and that digest. `model` must equal the one in `infra/dfo-v2/apis/env.auto.tfvars`. Merge the edit by itself. Its apply creates the service and the API's invoker grant, and sets the three `SEARCH_PARSER_SERVICE_*` variables on `dfo-prod-apis`, which starts a new revision.
4. Send a raw_text search. The API logs show a read by `parser:` and the model. If every read is a Gemini fallback, the API is not reaching the parser.

To read with Gemini alone, first apply with `stateless_deletion_protection` `false`, which otherwise refuses the removal, then take `image` out again. That apply removes the service and its settings and keeps the images. Then turn the protection on again.

## Component and dataset takedown Job

Set `datasets_takedown_image` to the verified dfo-apis digest and `datasets_takedown_operators` to the authorized operator groups or users. The plan fails without them. Run `datasets-maintenance admin takedown` or `admin withdraw` with argument overrides on `dfo-prod-datasets-takedown`. The Job uses the runtime DML role in both stores and can replace revoked objects in the two Datasets buckets. It reads the served graph release, to find the same table stored under another unit. Terraform reads the digest only when it creates the Job. The API service, the datasets worker and every apis Job that runs the application image carry `DFO_TAKEDOWN_COMPONENTS`. `DFO_EDGE_PURGE_DATASET_FILES` is set on the Jobs alone. Its code default is on, and only the dedicated takedown Job can read the Cloudflare zone credential, so each namespace sets it on the Jobs alone: off on the v2 maintenance Job, on for the production maintenance Job, and on for the takedown Job in production only.

No deploy moves the Job's image, and an apply leaves it as it is. A takedown starts by pointing the Job at the image the API serves, as dfo-apis's `deploy/takedown.md` describes. The update needs `roles/run.developer` on the Job and `roles/iam.serviceAccountUser` on its account, `dfo-prod-datasets-takedown`. A project owner has both. `datasets_takedown_operators` gives only the right to run the Job. The apis deployer holds neither role, because whoever can act as that account can delete and overwrite every object in both Datasets buckets and read the Cloudflare purge token.

In production publish a zone-specific Cache Purge token outside Terraform to `dfo-prod-cloudflare-datasets-purge`. Set `datasets_edge_purge_token_version` to its numeric version and `datasets_edge_purge_zone_id` to the zone in the edge stack. Only the dedicated takedown runtime can access it. The ordinary maintenance Job fails a dataset takedown at purge preflight before writing withdrawals. Use the dedicated Job and retry a failed purge there with the same arguments.
