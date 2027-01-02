# apis, prod

The prod root for the apis stack. Every `.tf` file here is a symlink into `infra/stacks/apis`, and `infra/dfo-dev/apis/README.md` documents that code. This directory has the backend, the lock file and the prod values in `env.auto.tfvars`.

## Apply order

Apply after `foundation`, `platform`, and `dcp`. `google_sql_provision_script.runtime_connect` grants CONNECT on databases `dcp` creates, so it fails if `dcp` has not applied. `platform`'s `allowed_consumer_projects` must list `prod-fin-observatory` for the PSC endpoint to connect. `datacommons_service_url` is copied from `dcp`'s outputs, and `psc_service_attachment_uri` and `dns_name` from `platform`'s.

Apply before the stacks that use this one's secrets and service:

- `ai` and `website` mount `dfo-prod-caller-principal`, and `website` also `dfo-prod-caller-hmac-key`. A rotation of the key (a bump of `caller_hmac_key_version`) changes every visitor's `ip:` caller id, and the website keeps the old key until it takes a new revision. "Caller HMAC key" in `infra/dfo-dev/apis/README.md` gives the steps, which here name `dfo-prod-website` and `--region europe-west1`.
- `telemetry` grants the replay Job access to `dfo-prod-verify-principal` and the Topics specs Job access to `dfo-prod-records-principal`.
- `website`'s share migration Job reads `dfo-prod-share-import-principal`. The secret and the import route it gates are removed once prod's shares are migrated ("Share import principal" in `infra/dfo-dev/apis/README.md`).

`dfo-prod-search-query-hmac-key` is mounted by `dfo-prod-apis` alone ("Search query HMAC key" in `infra/dfo-dev/apis/README.md`).

## Hand-made prerequisites

- Secret Manager secrets `dfo-prod-apis-gemini-api-key` (the service's key) and `dfo-prod-search-catalogue-gemini-api-key` (the search catalogue Job's key). Every prod Gemini key comes from one AI Studio project, `gen-lang-client-0530528735`, so the keys share that project's rate limits and the billing export shows their spend as one line. Cloud Monitoring's `serviceruntime.googleapis.com/api/request_count`, grouped by `credential_id`, splits requests by key. Plan fails while a secret does not exist, and a secret with no version fails the revision or the Job run at apply.
- The `dfo-prod-apis-principals` secret. Create it with `scripts/bootstrap-principals.sh prod-fin-observatory dfo-prod-apis-principals FILE`, as "Writing the secret" in `infra/modules/principals-secret/README.md` describes, and change its members with `scripts/bootstrap-principals.sh edit prod-fin-observatory dfo-prod-apis-principals`. Then dispatch the apply with `--ref main` and `stack=apis`. Plan fails while the secret does not exist.
- The `dfo-apis-deployer` service account, created by `foundation`.
- The Cloud Monitoring Slack channel `one-data-platform-alerts`, as "Alerts" describes. Plan fails while it does not exist.
- Values for `dfo-prod-dc-workshop-passcode`, `dfo-prod-dc-workshop-dfo-api-key` and `dfo-prod-dc-workshop-gemini-api-key`, which the stack creates with no version. Add each with `gcloud secrets versions add <secret> --project prod-fin-observatory --data-file=-` after the apply and before the workshop backend's first deploy. Gemini sets its limits per project: a key from a project the workshop alone uses bounds the workshop's spend, with limits set on that project's Generative Language API quotas page, and a key from a shared project shares that project's quota. The backend is the Cloud Run service `dc-workshop-backend`, which runs as `dfo-prod-dc-workshop` from images in the `dc-workshop` repository. It is deployed with `just deploy-backend` from the `DevelopmentFinanceObservatory/dc-workshop` repository ("Data Commons workshop backend" in `infra/dfo-dev/apis/README.md`).

## Handoff

`scripts/handoff.sh dfo-prod apis` sets every variable and secret dfo-apis's `production` GitHub Environment reads, from the outputs of `foundation` and this stack. `deploy_values` in `scripts/deploy-targets.sh` maps each name to its output.

## Alerts

Every alert policy in the stack notifies `one-data-platform-alerts`, a Cloud Monitoring channel that posts to the private Slack channel #one-data-platform-alerts. `alert_notification_channel` names it here and in the `website` and `telemetry` stacks. Plan fails in all three until the channel exists, and while two channels share the name.

Slack needs an OAuth grant, so the channel is made by hand:

1. In Slack, invite the Google Cloud Monitoring app to #one-data-platform-alerts.
2. In the Google Cloud console for `prod-fin-observatory`, open Monitoring, Alerting, Edit notification channels, and add a Slack channel.
3. Authorise the workspace, pick #one-data-platform-alerts, and set the display name to `one-data-platform-alerts`.

`Search failing on the apis service` opens when `dfo-prod-apis` logs three or more engine infrastructure errors, or answers three or more 5xx on `/api/search/resolve`, in 5 minutes. Two more policies open on one line each: `withholding_failed`, an answer that could not be rebuilt without withdrawn figures, and `withdrawn_datasets_stale`, a service that cannot read which datasets are withdrawn. `v2_alerts.tf` adds five for `/v2`. "Alert notifications", "Search failure alert", "Alerts on `/v2`" and "Withheld figures alerts" in `infra/dfo-dev/apis/README.md` describe the signals and the thresholds.

## Client-call metric

`dfo-prod-client-calls` is the same log-based metric as dev's, which `infra/dfo-dev/apis/README.md` describes.

## Caller authentication

`env.auto.tfvars` sets `allow_unauthenticated = false`, so the service refuses anonymous callers. The `website` and `ai` stacks grant their runtime accounts `roles/run.invoker` on `dfo-prod-apis`, and the `telemetry` stack grants it to `dfo-prod-analytics-replay` and `dfo-prod-analytics-topic-specs` while `analytics_jobs_enabled` is on. Prod has no eval reader. The Data Commons service is private too, and `dcp_access.tf` lists who may call it. "Caller authentication" in `infra/dfo-dev/apis/README.md` describes the token each caller sends and how to add a caller.

A person reaches the service through a local proxy that attaches their token, which needs a project role with `run.routes.invoke`. In prod only `roles/owner` holders have one, since `roles/editor` is held only by service accounts. Anyone else needs a `user:` or `group:` entry in the `invokers` object of `dfo-prod-apis-principals`. "Adding a developer" in `infra/dfo-dev/apis/README.md` shows the entry, and the write and the apply are those of "Hand-made prerequisites". The apply grants each member `roles/run.invoker` and `roles/run.viewer` on the service.

The proxy command:

```bash
gcloud run services proxy dfo-prod-apis --region europe-west1 --project prod-fin-observatory --port 8083
```

If `allow_unauthenticated = false` cuts off a caller, restore public access by hand:

```bash
gcloud run services add-iam-policy-binding dfo-prod-apis --region europe-west1 --project prod-fin-observatory --member=allUsers --role=roles/run.invoker
```

The next apply neither removes the manual binding nor reports it. Remove it with `remove-iam-policy-binding` and the same arguments once the caller is fixed. The removal takes about two minutes to take effect. Setting `allow_unauthenticated = true` in `env.auto.tfvars` instead makes Terraform own the binding.

## Visitor token verification

Publish the environment's public ES256 JWKS out of band to `dfo-prod-token-verify-keys`. Set `token_verify_keys_version` to its numeric version. The API runtime reads `/var/run/dfo-tokens/verify-keys.json` with issuer `https://dfo-prod.tokens.developmentfinance.org` and audience `api.developmentfinance.org`. Keep the old public key in the JWKS during signing key rotation until old tokens expire and any revision that signed them has stopped. Use a distinct key pair and `kid` in each environment.

## Workload grants

Set `datasets_service_token_audience` to the bare Cloud Run API origin used by callers to mint their Google ID token. The website, AI and replay clients forward the token as `x-dfo-service-token` for application checks as well as using Cloud Run IAM. While `v2_settings.DATASETS_PRINCIPAL_SOURCE` is `secret`, compare each allowed caller and operation against `service_account` and `principal_grants` in request logs. Include publish, pin, live refresh and verify wherever those callers are deployed. Record successful comparisons and a refusal for the wrong caller before switching authority to `account`. Legacy bearer mounts remain available during rollback. The `component_accounts` grant requires account mode and is exclusive to the website workload.

The website's share migration Job uses the website runtime account and a separate bearer secret. Workload authority grants that account no `share_import` right, so the Job stops working when authority moves to `account`. Its last run comes before that edit ([docs/switch-to-v2.md](../../../docs/switch-to-v2.md), step 5).

The `records` grant admits the Topics specs Job to the protected dataset members and exact version inputs reads. In secret mode the API mounts `dfo-prod-records-principal` as `RECORDS_PRINCIPAL` at its pinned version. Deploy an API revision that recognises `records` before applying the workload grant map. In account mode the record readers accept `dfo-prod-analytics-topic-specs` as the sole workload with this grant. Rotate the secret by incrementing `records_principal_version` outside the Job's daily 08:00 UTC execution window.

## v2 settings

[docs/switch-to-v2.md](../../../docs/switch-to-v2.md) gives the steps that turn v2 on and back in this environment, across the three services. This section describes the settings.

Account moves and deletions can record a fence even without component writes, and a withdrawal can require the new reader. After any such change, keep compatible readers and recovery workers serving while freezing new writes. Never clear a fence or withdrawal to pass the downgrade check. Keep recovery and the daily hold reconciliation running when pausing writes. Drain pending and running `component_pass` operations before rolling worker code back past the component pass runner.

`env.auto.tfvars` lists every v2 setting this stack renders for the API in `v2_settings`, each with its value. The API service, the worker and every apis Job that runs the application image have the map as their environment. Each off value equals what the application reads when the variable is unset, so the all-off map changes no behaviour, but the first apply that has the map rolls one new revision of the API and of the worker and updates every Job template. `scripts/apis-settings-parity.test.sh` checks that every container renders the map.

Turning v2 on is an edit to `env.auto.tfvars` merged to `main`, since the apply workflow plans with no `-var-file` and would undo an apply made any other way. `v2-on.tfvars` is the reference the edit copies from: its `v2_settings` map, the recover and reconcile schedules, and a placeholder for each value the owner supplies, which fails its validation until replaced. The plan's validations refuse an on map without the owner's values.

The turn-on takes three edits, and the parity script accepts the map in these states alone:

| State | The map | May go to |
| --- | --- | --- |
| off | every setting off | mounted |
| mounted | `v2-on.tfvars` with `DFO_V2_DEFINITION_ROWS`, `DFO_V2_IDENTITY`, `DFO_V2_LIVE_SLOT_PASS` and `DFO_EMIT_V2_PATHS` `"false"` | unlinked, off |
| unlinked | `v2-on.tfvars` with `DFO_EMIT_V2_PATHS` `"false"` | on, closed, off |
| on | `v2-on.tfvars` whole | unlinked, closed, off |
| closed | `v2-on.tfvars` with `DFO_V2_IDENTITY` `"false"`, and `DFO_EMIT_V2_PATHS` either way | unlinked, on, off |

Three of the settings that stay off in the first edit each wait for a maintenance run on the image that serves, with the rest of v2 on. `DFO_EMIT_V2_PATHS` waits for the website to serve `/v2`, and `scripts/v2-switch-order.test.sh` refuses it before. The closed state stops new version 2 definitions and leaves stored datasets served. The off state is the way below `/v2`, which dfo-apis's compatibility check refuses once the store holds v2 state. The script reads the state before the edit from the commit a pull request merges into, or by hand from where the branch left the one the environment applies from, and `V2_SETTINGS_BASE` names another commit. It refuses an edit that skips a step.

`DFO_EMIT_V2_PATHS` reaches the API service, worker and maintenance Job together so the same version's artifacts agree on their links.

`dfo_cors_origins` must list the website's origin before the website's v2 switches go on: the site's pages post to `/v2/search/resolve` and `/v2/datasets/{id}/versions` through its `/v2` gateway, which forwards the browser's `Origin`, and the API refuses a `/v2` POST from an `Origin` the list lacks. Each origin on the list can call every surface of the API from a browser, not only `/v2`. `v2-on.tfvars` sets it to `https://developmentfinance.org`, and `scripts/apis-settings-parity.test.sh` fails an apis tfvars file that mounts `/v2` search or datasets without its environment's website origin.

## Search query parser

`dfo-prod-search-parser` reads raw_text search queries for the API, `/api` and `/v2` alike, with the model that dev and v2 run: one to two instances with four CPUs and 2 GiB each, one kept warm, which costs about $39 in a month without a question. `infra/dfo-dev/apis/README.md` describes the service. A slow or failed read falls back to Gemini, and so does every read while the service is not declared.

Bring it up after the dfo-apis build that serves `/v2` is deployed, since earlier builds do not read `SEARCH_PARSER_SERVICE_URL`, and before the first turn-on edit, in the edit that sets `datasets_service_token_audience` (step 10 of [docs/switch-to-v2.md](../../../docs/switch-to-v2.md)). The API takes the service's URL, so an apply in which the service fails to start leaves the API as it was. In the turn-on edit that would put the worker and the Jobs on the new settings without the API.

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

3. Add `image` to `parser_service` in `env.auto.tfvars`: `europe-west1-docker.pkg.dev/prod-fin-observatory/search-parser/parser-serve@` and that digest. `model` must equal the one in `infra/dfo-v2/apis/env.auto.tfvars`. Merge it with no v2 setting. Its apply creates the service and the API's invoker grant, and sets the three `SEARCH_PARSER_SERVICE_*` variables on `dfo-prod-apis`, which starts a new revision.
4. Send a raw_text search. The API logs show a read by `parser:` and the model. If every read is a Gemini fallback, the API is not reaching the parser.

Turning v2 on or off leaves `parser_service` as it is. To read with Gemini alone, first apply with `stateless_deletion_protection` `false`, which otherwise refuses the removal, then take `image` out again. That apply removes the service and its settings and keeps the images. Then turn the protection on again.

## Component and dataset takedown Job

Before setting `v2_settings.DFO_TAKEDOWN_COMPONENTS` to `true`, set `datasets_takedown_image` to the verified dfo-apis digest, and put the authorised operator groups or users in the `takedown_operators` object of the `dfo-prod-apis-principals` secret (`scripts/bootstrap-principals.sh edit`). Run `datasets-maintenance admin takedown` or `admin withdraw` with argument overrides on `dfo-prod-datasets-takedown`. The Job uses the runtime DML role in both stores and can replace revoked objects in the two Datasets buckets. It reads the served graph release, to find the same table stored under another unit.

`DFO_EDGE_PURGE_DATASET_FILES` stays outside the `v2_settings` map. Its code default is on, and only the takedown Job can read the Cloudflare zone credential, so each namespace sets it on the Jobs alone: off on the v2 maintenance Job, on for the production maintenance Job once component takedown is on, and on for the takedown Job in production only.

No deploy moves the Job's image, and Terraform reads the digest only when it creates the Job. So a takedown starts by pointing the Job at the image the API serves, as dfo-apis's `deploy/takedown.md` describes. The update needs `roles/run.developer` on the Job and `roles/iam.serviceAccountUser` on its account, `dfo-prod-datasets-takedown`. A project owner has both. `takedown_operators` gives only the right to run the Job. The apis deployer has neither role, because whoever can act as that account can delete and overwrite every object in both Datasets buckets and read the Cloudflare purge token.

In production publish a zone-specific Cache Purge token outside Terraform to `dfo-prod-cloudflare-datasets-purge`. Set `datasets_edge_purge_token_version` to its numeric version and `datasets_edge_purge_zone_id` to the zone in the edge stack. Only the dedicated takedown runtime can access it. After activating the walk, the ordinary maintenance Job fails a dataset takedown at purge preflight before writing withdrawals. Use the dedicated Job and retry a failed purge there with the same arguments.
