# Isolated API and worker

Follow the [approval boundaries](../README.md#approval-boundaries) before granting any resource access. Verify that the same green v2 commit includes both APIs #809 and #810 before the first deploy.

This root uses the shared API stack in `v2-fin-observatory`. The API requires authenticated invocation. Only the internal task queue invokes the worker. The API has one to five instances with one CPU and 4 GiB each. The worker has one to four with two CPUs and 6 GiB each. Even with publication paused, applying this plan incurs charges. Obtain approval before applying any paid resources or copying data.

## Read-only replay

Run `terraform validate`, `terraform test`, and `bash tests/readonly.sh` after initialising the modules. The last check inspects the rendered mock plans with the actual replay file. It exercises both memo settings, `consumers.tfvars` and `load-test.tfvars`, and checks every dev grant, the builders' dev database and connection, and the generation references.

1. Use the v2 platform and the application stores from the DCP replay plan. Confirm the v2 SQL attachment and DNS name. Supply the approved provider versions through the two v2 Secret Manager references below before the workloads start. Keep access temporary and account for usage in dev. Keep the v2 invoker list empty unless a specific caller has approval.
2. Plan with `-var-file=readonly.tfvars` and the real v2 platform outputs. Confirm all application data, jobs, and buckets remain in v2. On the private dev mixer, grant invocation to the API, worker, search catalogue job, and both builders, and revision reads to the API, worker, and graph release job. Grant the graph release job `roles/spanner.databaseReader` on `dfo-dev-dc-db`. Grant the origin catalogue job the same role, `roles/spanner.viewer` on `dfo-dev-dc-instance`, `roles/bigquery.connectionUser` on `dfo_dev_dc_spanner_connection`, and `roles/bigquery.jobUser` on `dev-fin-observatory`, where its queries run. Confirm there is no other dev grant. Apply only the reviewed plan.
3. Before deploying, stage the approved origin build and the graph manifest and parts in the respective v2 buckets. Verify content hashes, formats, and the graph manifest's serving revision against the private mixer at 100% traffic. Publish each `current.json` pointer last. Then run both image verifiers against those pointers. Match the builder and declaration hashes with the dev exclusion list empty, including IATI. Stop on any failure. The deployment workflow tries to build if verification fails, and the v2 jobs then build from dev's Spanner database and mixer. Check that deployment verifies both publications and builds its own search catalogue.
4. Verify migrations, authenticated probes, the worker, and the deployed maintenance image. Refresh the plan with the same file to activate cleanup. Leave all publication schedules paused. Measure with the memo off, then add `-var-file=memo.tfvars` after the same file for the enabled run. Record mixer revision and release identity before and after each run. Discard a comparison if either changed unexpectedly.
5. Omit the memo override to drain. Coordinate a deployment freeze, stop callers, revoke temporary operator invocation, wait for workers, settle claims, empty the memo, and verify cleanup. After all rows and claims are settled, plan with `-var-file=readonly.tfvars -var-file=consumers.tfvars -var-file=drain.tfvars`, in that order. If `consumers.tfvars` was never applied, leave it out. Review the removal of exactly 13 dev IAM memberships: eight on the mixer, three on Spanner, and two for BigQuery. Verify all three service minimums (API, worker and parser) drop to zero and all schedules pause. Retain the same files for subsequent plans. Verify traffic follows the zero-minimum revisions, remove stale candidate tags, and confirm actual instance counts reach zero. Disable temporary provider versions, confirm no traffic remains, and stop the v2 Cloud SQL instance with activation policy NEVER. Freeze platform applies until an approved restart, as the normal plan can restart SQL. Verify the stopped state, retained storage costs, backup expiry, and bucket soft-delete periods. Keep deletion protection until the disposal owner reviews the separate store removal plan. Follow the rollback checks in the [gate record](../README.md#evidence-required-before-measurement).

## Consumer mounts

The v2 deployment runs with two files, in this order, on every plan:

```sh
terraform plan -var-file=readonly.tfvars -var-file=consumers.tfvars
```

`readonly.tfvars` keeps the graph dev's and read-only. `consumers.tfvars` mounts every `/v2` route group: service, datasets, jobs, search, graph and components. Components are writable. The API reads the graph through the private dev mixer and stores datasets, components, shares and their files in this project's own Postgres and buckets, so the overlay adds no grant on a dev resource. `tests/readonly.sh` checks that.

The overlay also turns on:

- identity version 2, which declares `POST /v2/datasets`;
- keeping, which lets a snapshot share keep its versions;
- answer shares, which need keeping and let the website's search page share a v2 answer;
- component takedown, which creates the `dfo-v2-datasets-takedown` Job;
- account authority (`DATASETS_PRINCIPAL_SOURCE` is `account`), with the ai and website runtime accounts registered;
- the five-minute `recover` tick and the daily `reconcile-slot-holds` tick;
- v2 links (`DFO_EMIT_V2_PATHS`): new bundles and citations link to `/v2` paths, which the website's gateway serves;
- reduced search cache layers, which drop the part memo and the parsed-query lookup for raw text;
- class admission, which gives answers, streams, builds, waits, pages and background work a limit each.

`DFO_V2_ANSWER_MEMO` is off here and in production.

### Settings that need a Job run first

The map equals production's `v2-on.tfvars` except for two settings. Each stays off until the maintenance Job has run once, with this overlay applied and the setting still off. `scripts/apis-settings-parity.test.sh` lists both with their reasons and fails on any other difference. After a run, set its value to `"true"` in `consumers.tfvars` and delete its line from the script's `V2_DIFFERS`.

`DFO_V2_DEFINITION_ROWS` makes Search store the definition of each dataset an answer names, so that `/v2` can build it. An answer that names a stored row which defines no dataset then fails with a retryable 503. An API image without the canonical form check can have written such rows. Once no such image serves traffic, count them with a dry run, which writes nothing in the stores:

```sh
gcloud run jobs execute dfo-v2-datasets-maintenance --region=northamerica-northeast1 --project=v2-fin-observatory \
  --wait --args=admin,repair-definition-rows,--dry-run
```

Its `datasets_definition_rows_repaired` log line must read `rewritten` 0 and `deleted` 0. If it does not, stop and read `deleted` with the apis owner before the same command without `--dry-run`. That run changes definition rows in `datasets.memo` in this project's Datasets Postgres: it rewrites a row stored in another form and deletes a row that defines no dataset.

`DFO_V2_LIVE_SLOT_PASS` makes a live share serve the version its slot holds, which the worker moves when newer data arrives. A slot with no hold does not move. Settle the live shares once:

```sh
gcloud run jobs execute dfo-v2-datasets-maintenance --region=northamerica-northeast1 --project=v2-fin-observatory \
  --wait --args=reconcile-slot-holds
```

With the setting off, the run pins the version each live share slot shows, ends the slots' hold rows, and ends the holds of answer shares that are gone. It can also queue builds for stale datasets that live components follow. It writes to this project's Postgres and buckets and reads the graph. It must exit 0 with a `datasets_slot_holds_reconciled` line. The daily tick is the same run, so one that passed after this overlay was applied counts. Run the command again after the setting goes on, so that every live slot takes its hold.

Without `readonly.tfvars`, consumer_mounts.tf fails the plan: every `/v2` mount needs `use_dev_mixer`, which the stack's validations tie to the rest of that file. Each overlay restates the whole `v2_settings` map, so the last file layered sets every key, and `consumers.tfvars` and `memo.tfvars` do not combine.

### Cited frames grant

`datasets_backfill_reads_ai_frames` gives `dfo-v2-apis-run` `roles/storage.objectViewer` on `v2-fin-observatory-ai-materialisation-store`, the frame bucket ../ai creates. The cutover rehearsal's `admin cited-frames-gate` and `admin backfill-cited-frames` runs on the maintenance Job read it. Nothing else does, so the overlay leaves the grant off. ../ai creates the bucket, so apply it first. Plan with the grant only while one of those runs is due:

```sh
terraform plan -var-file=readonly.tfvars -var-file=consumers.tfvars -var=datasets_backfill_reads_ai_frames=true
```

After the last run, plan without the `-var` and apply. That plan removes the one grant.

### Operator inputs

Pass these as `TF_VAR_` environment variables on every plan. The plan fails without them.

| Variable                      | Value                                                                                                  |
| ----------------------------- | ------------------------------------------------------------------------------------------------------ |
| `token_verify_keys_version`   | The numeric version of `dfo-v2-token-verify-keys` that holds the public key set                        |
| `datasets_takedown_image`     | The dfo-apis image by digest, from this project's `datacommons` repository, to create the takedown Job on |
| `datasets_takedown_operators` | A list of `group:` or `user:` members who may run the takedown Job, such as `["group:<address>"]`      |

### Signing key pair

This root creates the empty containers `dfo-v2-token-signing-key`, for the website's private JWK, and `dfo-v2-token-verify-keys`, for the API's public key set. The block below makes one P-256 pair with its own `kid` and publishes both. The private key goes from the Node process to `gcloud` through a pipe, so no file, argument, log line or terminal holds it. The block prints the two version names. It needs Node, and an account that may add versions to both secrets.

```sh
node --input-type=module <<'JS'
import { generateKeyPairSync, randomUUID } from 'node:crypto';
import { spawnSync } from 'node:child_process';

const { privateKey } = generateKeyPairSync('ec', { namedCurve: 'P-256' });
const { kty, crv, x, y, d } = privateKey.export({ format: 'jwk' });
const kid = `dfo-v2-${randomUUID()}`;
const publish = (secret, value) => {
    const run = spawnSync(
        'gcloud',
        ['secrets', 'versions', 'add', secret, '--project=v2-fin-observatory', '--data-file=-', '--format=value(name)'],
        { input: JSON.stringify(value), stdio: ['pipe', 'inherit', 'inherit'] },
    );
    if (run.status !== 0) {
        console.error(`${secret}: no version published`);
        process.exit(1);
    }
};
publish('dfo-v2-token-verify-keys', { keys: [{ kty, crv, x, y, kid, alg: 'ES256', use: 'sig' }] });
publish('dfo-v2-token-signing-key', { kty, crv, x, y, d, kid });
JS
```

The number that ends each printed name is the version. Export the first as `TF_VAR_token_verify_keys_version` for this root and the second as `TF_VAR_token_signing_key_version` for ../website. If the second publish fails, run the block again and use the two versions of the run that completes. The key set it publishes holds the new key alone, so use it for the first pair. A rotation needs a set that also holds the old public key (Visitor token verification, below).

Check that both versions hold one pair. This needs an account that may read both secrets, keeps their values inside the Node process, and prints `same key pair`:

```sh
node --input-type=module <<'JS'
import { spawnSync } from 'node:child_process';

const read = (secret, version) => {
    const run = spawnSync(
        'gcloud',
        ['secrets', 'versions', 'access', version, `--secret=${secret}`, '--project=v2-fin-observatory'],
        { encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'] },
    );
    if (run.status !== 0) process.exit(1);
    try {
        return JSON.parse(run.stdout);
    } catch {
        console.error(`${secret}: not JSON`);
        process.exit(1);
    }
};
const { TF_VAR_token_verify_keys_version: verify = '', TF_VAR_token_signing_key_version: signing = '' } = process.env;
const { keys = [] } = read('dfo-v2-token-verify-keys', verify);
const { kid, x, y } = read('dfo-v2-token-signing-key', signing);
const same = Boolean(kid) && keys.some((key) => key.kid === kid && key.x === x && key.y === y);
console.log(same ? 'same key pair' : 'DIFFERENT key pairs');
process.exit(same ? 0 : 1);
JS
```

To undo a publish, disable both versions once no applied plan names them. An instance cannot start on a disabled version:

```sh
gcloud secrets versions disable "$TF_VAR_token_verify_keys_version" --secret=dfo-v2-token-verify-keys --project=v2-fin-observatory
gcloud secrets versions disable "$TF_VAR_token_signing_key_version" --secret=dfo-v2-token-signing-key --project=v2-fin-observatory
```

### Order

On a new project, apply ../foundation, ../platform, ../dcp, this root with `readonly.tfvars` alone, ../deploy-identity, ../ai and ../website before turning components on. ../ai and ../website grant their own accounts access to resources this root creates, and ../website reads secrets ../ai creates. Those first two applies set their v2 switches to empty with `-var='harness_v2={}'` and `-var='website_v2={}'`.

To turn components on where all three services run, take these steps in order. The checks call the private services as you, so your account must be in the `invokers` of `dfo-v2-apis-principals`:

```sh
API=https://dfo-v2-apis-950587840944.northamerica-northeast1.run.app
WEBSITE=https://dfo-v2-website-950587840944.northamerica-northeast1.run.app
ID_TOKEN="$(gcloud auth print-identity-token)"
```

1. Rehearse the downgrade and get release approval ([Component writes and rollback](#component-writes-and-rollback)). The rehearsal runs on isolated copies and needs nothing from the apply.
   - Check: the section's command gives the result the section states for each copy, and the approval is recorded.
   - Undo: delete the copies.
2. Publish the [signing key pair](#signing-key-pair), with the check and undo there.
3. Confirm that all three services run images from their `v2` branches. The apis deploy migrates both stores before it moves traffic. This step changes nothing, so it has no undo.
   - Check: each line reads `success`, then the same commit twice: the one deployed and the tip of `v2`. `skipped`, or a line with no first word, means nothing was deployed. No rollback may have run since; the apis service names its image by commit.

     ```sh
     for repo in apis website ai; do
       slug="DevelopmentFinanceObservatory/$repo"
       run="$(gh run list --repo "$slug" --workflow deploy-v2.yml --branch v2 --limit 1 --json databaseId --jq '.[].databaseId')"
       gh run view "$run" --repo "$slug" --json headSha,jobs \
         --jq '"\([.jobs[] | select(.name | test("^deploy")) | .conclusion] | join(" ")) \(.headSha)"' | tr '\n' ' '
       gh api "repos/$slug/commits/v2" --jq .sha
     done
     gcloud run services describe dfo-v2-apis --region=northamerica-northeast1 --project=v2-fin-observatory \
       --format='value(spec.template.spec.containers[0].image)'
     ```

4. Apply this root with both files, and `-var-file=catalogue-schedule.tfvars` last if the origin catalogue schedule is on, since a plan without it pauses the schedule. Existing v1 charts, search, datasets and shares keep serving. The website and harness do not call the component routes yet. Account authority starts here for every caller: one whose image sends only the shared secret, without its Google ID token in `x-dfo-service-token`, loses its publish, pin and refresh grants.
   - Check: this prints a 401 problem with the code `unauthenticated`, since a component write needs a visitor. A 404 means no component mount, and a 405 means writes are off.

     ```sh
     curl -sS -w '\n%{http_code}\n' -X POST "$API/v2/components" \
       -H "X-Serverless-Authorization: Bearer $ID_TOKEN" -H 'Content-Type: application/json' -d '{}'
     ```

   - Undo: keep both files, set `DFO_V2_COMPONENT_WRITES` to `"false"` in `consumers.tfvars` and apply. The check then prints 405. Leave the component mount, takedown and both schedules on, so issued ids stay readable. Removing the takedown Job needs a separate apply with `stateless_deletion_protection` off.
5. Apply ../website. It signs visitor tokens and serves component pages. Studio still creates v1 charts.
   - Check: this prints a 403 problem with the code `cross_origin`, since the request names no origin. A 404 means visitor tokens are off.

     ```sh
     curl -sS -w '\n%{http_code}\n' -X POST "$WEBSITE/api/guest" -d '' -H "X-Serverless-Authorization: Bearer $ID_TOKEN"
     ```

   - Undo: apply ../website with `-var='website_v2={versions_enabled=true,search_enabled=true,studio_seed_enabled=true,component_accounts_enabled=true}'`. Keep `component_accounts_enabled` on: with it off, a guest who signs in keeps their pages apart from the account until it is on again, and the cookie that links the two lasts 30 days. Account deletion asks the API to remove the account's components either way, once a server has started with it on. The check then prints 404. Charts stored as components stay in the API, and the website does not show them until you redo this step.
6. Apply ../ai. Studio and the public MCP server create charts as v2 components.
   - Check: ask Studio for a new chart, then run this. It prints 201.

     ```sh
     gcloud logging read 'resource.type="cloud_run_revision" resource.labels.service_name="dfo-v2-apis" httpRequest.requestMethod="POST" httpRequest.requestUrl:"/v2/components" httpRequest.status=201' \
       --project=v2-fin-observatory --freshness=10m --limit=1 --format='value(httpRequest.status)'
     ```

   - Undo: apply ../ai with `-var='harness_v2={}'`. New charts are v1 again.

Undo in reverse, from step 6 to step 4. Otherwise the harness stores components that the website cannot show, or calls writes that the API refuses. Pass an undo's `-var` on every later plan until you redo the step. To merge the step 4 undo, list `DFO_V2_COMPONENT_WRITES` with its reason in `V2_DIFFERS` (Settings that need a Job run first, above), change its value in `tests/consumers/components.tftest.hcl`, and merge the switch values of the step 5 and 6 undos with it, since their tests require writes. Those tests, `tests/v2.sh` in ../website and ../ai and ../website/tests/v2.tftest.hcl, require every switch on, so change them with the values.

## Load test

`load-test.tfvars` holds the API settings the load test measures: an instance takes requests only once it is warm, its CPU stays allocated between requests, and one instance takes 250 requests at once. Apply it by hand for the test, in this environment alone. Layer it last, and pass every other file and operator input the environment runs with.

Warm start loads published Graph documents, so the overlay also turns `graph_publish_documents` on. The graph release and origin catalogue jobs then write the documents to this project's release bucket and read the pages from the dev mixer. The overlay adds one read-only grant on dev, `roles/run.viewer` on the mixer for `dfo-v2-origin-catalogue-job`. Get approval for it as for the others.

Freeze deployments and other applies of this root for the length of the test.

```sh
SCOPE=(--region=northamerica-northeast1 --project=v2-fin-observatory)
FILES=(-var-file=readonly.tfvars -var-file=consumers.tfvars -var-file=load-test.tfvars)
```

1. Record the settings to go back to. The first command's second value is the concurrency. The second command prints `ENABLED` while the origin catalogue schedule runs, which here means the environment was applied with `catalogue-schedule.tfvars`, and `PAUSED` otherwise. "Go back" needs both:

   ```sh
   gcloud run services describe dfo-v2-apis "${SCOPE[@]}" \
     --format='value(status.latestReadyRevisionName,spec.template.spec.containerConcurrency)'
   gcloud scheduler jobs describe dfo-v2-origin-catalogue-tick --location=northamerica-northeast1 \
     --project=v2-fin-observatory --format='value(state)'
   ```

2. Publish the documents before any instance waits for them. Plan and apply with warm start off. Always-allocated CPU and the 250 requests go on with this apply:

   ```sh
   terraform plan "${FILES[@]}" -var=warm_before_ready=false
   ```

   Then check the reader formats and publish the documents of the serving release and catalogue. Stop if either run fails:

   ```sh
   gcloud run jobs execute dfo-v2-graph-release "${SCOPE[@]}" --wait --args=-m,dfo_data_tools.release.jobs.verify
   gcloud run jobs execute dfo-v2-graph-release "${SCOPE[@]}" --wait --args=-m,dfo_apis.graph.release_documents,--current
   ```

3. Measure a cold start as "Rehearse warm startup without moving traffic" in `infra/dfo-dev/apis/README.md` describes, on `dfo-v2-apis`, and restore the template as it says, but with `--no-cpu-throttling`, which step 2 set. Export the slowest start, in whole seconds, as `TF_VAR_warm_start_sample_seconds`. The plan refuses a start of 240 seconds or more, the limit of the startup probe.
4. Plan and apply with `"${FILES[@]}"` alone. Check that the new revision is ready and logs no `Graph cache warmup failed`: that line means the instance started cold, and the test would measure the wrong thing.
5. Run the load test.

A new graph release, origin catalogue or dev mixer revision during the test makes the published documents out of date, and instances can then start cold. Record all three before and after, and discard a run in which one moved. Turn the origin catalogue schedule off for the test.

To measure one setting without another, override it after the files, such as `-var=warm_before_ready=false` or `-var=apis_max_request_concurrency=160`.

### Go back

1. Turn warm start off while the documents are still published: plan and apply with `"${FILES[@]}" -var=warm_before_ready=false`.
2. Plan and apply with the files the environment ran with before and the concurrency recorded in step 1 of the test:

   ```sh
   terraform plan -var-file=readonly.tfvars -var-file=consumers.tfvars -var=apis_max_request_concurrency=RECORDED
   ```

   If the schedule was `ENABLED`, add `-var-file=catalogue-schedule.tfvars` after `consumers.tfvars`. A plan without it leaves the schedule paused.

   Without the `-var` the service keeps 250, since a plan with no value leaves the live one. Later plans need no `-var`. This plan also removes the grant on the dev mixer, stops publication and lets Cloud Run throttle the CPU between requests again. The published documents stay in the bucket, and nothing reads them.
3. Check the result with the commands that recorded the settings.

A setting that the test settles belongs in each environment's `env.auto.tfvars`, in a change of its own.

## Dedicated backend prerequisites

Plan after the v2 foundation, platform and DCP roots. Pass the platform outputs `psc_service_attachment_uri` and `dns_name` as `TF_VAR_platform_psc_service_attachment_uri` and `TF_VAR_platform_dns_name`. Check the DCP service name, connection, database, users and bucket names against `env.auto.tfvars`. Use the isolated network and sanitized inputs only.

Supply fresh v2 credentials in Secret Manager. The API and search catalogue read `dfo-v2-apis-gemini-api-key`. The Jev binder reads `dfo-v2-typesafe-api-key`. Start `dfo-v2-apis-principals` with `{"invokers":{}}` unless a specific operator needs access. The deployer has an invoker grant on this service and permission to mint its own ID token for the candidate probe. The public website address uses a reserved invalid domain for rendered links. This plan has no public website or workshop backend.

## Review and activation

1. Run `terraform init -backend=false -lockfile=readonly`, `terraform validate` and `terraform test` for offline checks. The tests mock Google resources. They do not prove IAM access, publication, service startup or latency.
2. With authorized credentials, initialize the GCS backend and review `terraform plan` against the isolated project. The initial plan pauses all schedules on the placeholder image, enables request metrics and keeps the answer memo off. The placeholder containers ignore the graph flags. The first deployment through the protected v2 branch must publish and verify the origin catalogue and graph release before either application starts. Verify an authenticated warm probe and check that both migration jobs passed. Confirm that the maintenance job has the deployed image. Before worker tests, review and apply a fresh plan without `gate.tfvars` to activate cleanup. Verify all three cleanup schedules are running. Daily `sweep` and `age-operations` and the five-minute `sweep-export-claims` stay enabled from that point through measurement and drain. Budget for those executions until shutdown.
3. Review `terraform plan -var-file=gate.tfvars` after publication and before the weekly sample. This starts the graph, origin and render-ahead schedules. Search catalogue builds follow graph publication. Add `-var-file=memo.tfvars` after it for the memo run, and omit it for the comparison with the same schedules. Configuration changes can serve a new revision without running the image deployment probe. Before sending the sample, verify each serving revision with an authenticated probe and check the maintenance image after any failed deploy. Require the deployed lookup p95, per-instance hit and miss counts, and release changes from `scripts/step_one_weekly.sql` in the APIs repository.
4. To end the sample, plan without the gate file. This pauses publication and render-ahead and disables the memo while preserving release access. Drain enabled revisions and verify scheduled cleanup continues until rows and claims are gone. Check the expired row count directly because the job can succeed even when memo cleanup fails. Empty the memo before reverting to an image without cleanup. Keep the migration history intact.

## Origin catalogue schedule

The origin catalogue job, when scheduled, runs every 15 minutes and builds only when its inputs have changed. To schedule it during a test period, add `-var-file=catalogue-schedule.tfvars` last to the files the environment runs with, and plan without it afterwards to pause the schedule again. The graph release, search catalogue and render-ahead schedules stay paused. The job's two alert policies are always enabled, and `alert_notification_channel` is unset here, so a failed build opens an incident in Cloud Monitoring and notifies nobody. The "Origin catalogue job not running" policy also opens an incident 2.5 hours after the last run once the schedule is paused.

With `readonly.tfvars`, the job's BigQuery queries run in and are billed to `dev-fin-observatory`: the job uses the project of its connection, `ORIGIN_CATALOGUE_BQ_CONNECTION`, unless `ORIGIN_CATALOGUE_BQ_PROJECT` names another, and this stack sets only the connection.

## Visitor token verification

The API runtime reads `/var/run/dfo-tokens/verify-keys.json`, the version of `dfo-v2-token-verify-keys` that `token_verify_keys_version` names, with issuer `https://dfo-v2.tokens.developmentfinance.org` and audience `api.developmentfinance.org`. Keep the old public key in the JWKS during signing key rotation until old tokens expire and any revision that signed them has stopped. Use a distinct key pair and `kid` in each environment.

## Workload grants

`consumers.tfvars` sets `datasets_service_token_audience` to the API's bare Cloud Run origin, for which the website and ai services mint their Google ID token. They send it as `x-dfo-service-token` for the application checks, beside the token Cloud Run IAM checks. Under account authority the ai account holds the publish and refresh grants, and the website account the pin, refresh and `component_accounts` grants. No v2 caller holds the verify or share import grant.

Request logs carry `service_account` and `principal_grants` for each first-party call. After the apply, check that the lines for the ai and website accounts name their grants. Then check that another account is refused. The deployer may invoke this service and holds no grant. Send its token, which needs `roles/iam.serviceAccountTokenCreator` on it:

```sh
API=https://dfo-v2-apis-950587840944.northamerica-northeast1.run.app
OTHER_TOKEN="$(gcloud auth print-identity-token --audiences="$API" --include-email \
  --impersonate-service-account=dfo-apis-deployer@v2-fin-observatory.iam.gserviceaccount.com)"
curl -sS -w '\n%{http_code}\n' "$API/internal/presentation/catalogue" \
  -H "X-Serverless-Authorization: Bearer $OTHER_TOKEN" -H "x-dfo-service-token: $OTHER_TOKEN"
```

It prints a 403 problem with the code `forbidden`. A 401 means the API could not verify the token as an account, so the check proves nothing.

`isolated_service_accounts` names the accounts and grants them no IAM role. The ai and website roots own their accounts' `roles/run.invoker` on this service (`ai_apis_invoker` and `website_apis_invoker`), and the website root owns its account's access to `dfo-v2-token-signing-key`, so each binding has one Terraform owner. A replay account, which no other v2 root holds, would get its invoker role here (`isolated_service_invoker`).

## Component writes and rollback

Rehearse a downgrade to the previous image before the apply that turns components on, which enables account callbacks, withdrawals and writes together. On separate isolated copies, delete an account with no components, withdraw a mapped page and a card that a shared slot shows, create a native component, and take down a version that a shared card draws. Pause writes on each copy. Check the rollback refusal after each case, including after cleanup. Verify that the current reader still hides the withdrawn page and the shared card's numbers, and that repair still runs.

Run the check from an apis checkout at the commit of the newest image deployed here, which the two migration Jobs hold. After a rollback that image is newer than the one that serves. An older checkout does not know the protections added since, and can approve an image that shows withdrawn data. Set `PREVIOUS_COMMIT` to the previous image's commit, and point the `DATASET_STORE_*` and `PRESENTATION_STORE_*` settings at the copy:

```sh
python3 .github/scripts/migration_manifests.py "$PREVIOUS_COMMIT" manifests
uv run python -m dfo_apis.stores.database.migrate verify-compatible --other-manifest manifests/datasets.json
uv run python -m dfo_apis.presentation.store.migrate verify-compatible --other-manifest manifests/presentation.json
```

Each command checks a rollback, its default direction: whether the previous image can replace the newest one. The result depends on the previous image. The first three cases are each guarded by a migration, and `manifests/presentation.json` lists the ones that image holds:

- `1000_v2_component.sql`: `v2_components_present`, for the native component.
- `1001_component_write.sql`: `component_subjects_present`, for the deleted account.
- `1003_component_withdrawal.sql`: `component_withdrawals_present`, for the withdrawn page.

A takedown can also block the whole dataset, so that no new version of it is built or published. `manifests/datasets.json` guards that twice, while a block stands: by `1029_v2_dataset_block.sql`, `dataset_blocks_present`, and by the protection `dataset_blocks_in_api`, `dataset_blocks_in_api_present`, since an image with the migration alone can still build the blocked dataset through `/api`.

Withdrawn data is guarded by code as well, for the withdrawn card and for the takedown. An image that hides withdrawn data states so, and both manifests list what it states under `honours`, beside `dataset_blocks_in_api`:

- `withdrawn_versions_in_shares`: `share_withdrawals_present` and `share_revocations_present` from the Datasets store, for a version taken down, and `slot_withdrawals_present` from the Presentation store, for a component that an operator or its owner withdrew and that an old card or a share slot maps to.
- `withdrawn_versions_in_components`: `component_card_withdrawals_present` and `component_card_revocations_present` from the Datasets store, for a version taken down, since a stored card holds its numbers too.
- `withdrawn_components_and_inputs_in_shares`: `share_input_withdrawals_present` and `share_input_revocations_present` from the Datasets store, for a version taken down that a shared computed card reads, and `operator_withdrawals_present` from the Presentation store, for a component that an operator withdrew.
- `withdrawn_inputs_at_computed_addresses`: `computed_address_withdrawals_present` and `computed_address_revocations_present` from the Datasets store, for a version taken down that a computed frame reads, since the frame's own address serves its numbers too.

The `_revocations_present` codes appear only when the version replaced an old version record.

If a manifest lacks a migration or a protection, the command for that store must refuse on that case's copy, with its code in a `refused` line. If the manifest holds the migration or the protection, the code must not appear. The previous image can run after writes open only if both commands exit 0 on every copy.

Get release approval before the apply that turns components on, since any case above can close this rollback window. Account moves and deletions can record a fence even without component writes. A withdrawal can require the new reader. After any such change, keep compatible readers and recovery workers serving while freezing new writes. Never clear a fence or withdrawal to pass the downgrade check.

The exit status names one code, and the `refused` lines name them all. A status from 20 to 44 stands for a code that no override passes. 10 stands for `slot_withdrawals_present` and 11 for `migration_digest_differs`, and both appear only when no code from 20 on refuses beside them. An image from before these statuses exits 3 for every refusal. Exit 4 means that the check did not run: fix the setting or the store that its `unchecked` line names.

On a refusal, keep the serving image, pause component writes as described below, and pick a target that holds the migration or states the protection. For `precondition_rows`, let the work that clears those rows end and check again. The table under "Compatibility check" in `deploy/README.md` of the apis repository gives the next step for each code.

An image from before `9a682acbe` can show the numbers of a version that was taken down in the shares that hold it. Turning the component mounts off does not make such an image safe, since the takedown rows stay in the store. After the first takedown, or the first withdrawal of a component by an operator or its owner, go back only to an image that states every protection above. The one exception is the `slot_withdrawals_present` case below.

To go back, dispatch **Deploy v2** with **rollback** selected and `target_sha` set to the full commit of the target, as "Roll back" in `deploy/README.md` of the apis repository describes. It checks the live stores before traffic moves.

The deploy workflow runs the same check, and its input `override_compatibility` takes one of two values:

- The full commit being deployed passes three refusals. It passes `migration_digest_differs`, once `git diff` shows that both files apply the same statements. It passes `slot_withdrawals_present` for a target that holds `9a682acbe` and not `699197f2b`, which hides the data and predates the statement. It passes the revert of a protection whose deploy failed before traffic moved: dispatch that revert as a deploy, with **rollback** cleared, and only when the refusal says that the serving commit does not state the protection either.
- The commit, one space and the word `unread` also passes whatever the check could not read. That includes every refusal by an image that exits 3, so a code from 20 on may be among them and withdrawn data may be public again. Read the execution's log first. Use this value only when an outage leaves no other way back and each code the log names may be overridden.

A value passes every refusal it covers at once, so read every `refused` and `unchecked` line of both stores first. For the revert, that refusal must be the only one. Neither value passes a status from 20 on, or a deploy that drops a protection the serving image states.

To pause durable writes, set `DFO_V2_COMPONENT_WRITES` to `"false"` in `consumers.tfvars` and apply. Leave reads, recovery and takedown on so issued identifiers remain readable and stale work settles. While writes are off, `admin takedown` exits 1 and writes nothing if it would withdraw live share slots that a component pass could move to clean data, or if it cannot count those slots. Turn writes on first, or add `--withdraw-live-slots` to accept the loss of those slots. Use the flag at once when the withdrawal is urgent. Before an incompatible worker downgrade, confirm there are no pending or running `component_pass` operations.

Keep `consumers.tfvars` on every later plan, the drain included. Dropping it plans the removal of the takedown Job, which `stateless_deletion_protection` refuses.

## Search query parser

`parser_service` in `env.auto.tfvars` declares `dfo-v2-search-parser`, which reads raw_text search queries for the API. It has one to two instances with four CPUs and 2 GiB each. `infra/dfo-dev/apis/README.md` describes the service. It runs dev's image, copied by digest, so both environments read a query with the same model. One instance stays warm until the drain sets `parser_min_instances` to zero.

The service needs its image and the image needs the repository, so the first bring-up takes two applies. Pass the overlay files the environment is running with to both. `dfo-v2-apis` must already run a dfo-apis build that reads `SEARCH_PARSER_SERVICE_URL`.

1. Apply with `-var='parser_service={model="exp9-D-all-Q8_0+exp9-D-all-65k-Q8_0"}'`. This creates the `search-parser` repository alone.
2. Copy the image, as an operator with `roles/artifactregistry.reader` on dev's repository and `roles/artifactregistry.writer` on v2's. The last command must print the digest in `env.auto.tfvars`:

   ```sh
   gcloud auth configure-docker northamerica-northeast1-docker.pkg.dev
   docker buildx imagetools create \
     -t northamerica-northeast1-docker.pkg.dev/v2-fin-observatory/search-parser/parser-serve:exp9-D-all-Q8_0 \
     northamerica-northeast1-docker.pkg.dev/dev-fin-observatory/search-parser/parser-serve@sha256:9aad2a5ef92e7d369d226137f1835836d592c234c8c0bb8f61425a2d1f5f37a0
   docker buildx imagetools inspect \
     northamerica-northeast1-docker.pkg.dev/v2-fin-observatory/search-parser/parser-serve:exp9-D-all-Q8_0
   ```

3. Apply without the override. This creates the service and the API's invoker grant, and sets the three `SEARCH_PARSER_SERVICE_*` variables on `dfo-v2-apis`, which starts a new revision.
4. Send a raw_text search. The API logs show a read by `parser:exp9-D-all-Q8_0+exp9-D-all-65k-Q8_0`. If every read is a Gemini fallback, the API is not reaching the parser.

## Component and dataset takedown Job

`consumers.tfvars` turns `DFO_TAKEDOWN_COMPONENTS` on, which needs `datasets_takedown_image`, the verified dfo-apis digest, and `datasets_takedown_operators`, the authorized operator groups or users. v2 has no Cloudflare zone, so the Job runs with `DFO_EDGE_PURGE_DATASET_FILES` off and no Cloudflare setting: it withdraws the versions, components and pages, writes the tombstones, logs `dataset_file_purge_skipped` with the version tags, and exits 0 when the rest succeeded. Run `datasets-maintenance admin takedown` or `admin withdraw` with argument overrides on `dfo-v2-datasets-takedown`. The Job uses the runtime DML role in both stores and can replace revoked objects in the two Datasets buckets. Terraform reads the digest only when it creates the Job. The API service, the datasets worker and every apis Job that runs the application image carry the whole `v2_settings` map, and `scripts/apis-settings-parity.test.sh` checks that they agree. `DFO_EDGE_PURGE_DATASET_FILES` stays outside the map. Its code default is on, and only the dedicated takedown Job can read the Cloudflare zone credential, so each namespace sets it on the Jobs alone: off on the v2 maintenance Job, on for the production maintenance Job once component takedown is on, and on for the takedown Job in production only.

No deploy moves the Job's image, and an apply leaves it as it is. A takedown starts by pointing the Job at the image the API serves, as dfo-apis's `deploy/takedown.md` describes. The update needs `roles/run.developer` on the Job and `roles/iam.serviceAccountUser` on its account, `dfo-v2-datasets-takedown`. A project owner has both. `datasets_takedown_operators` gives only the right to run the Job. The apis deployer holds neither role, because whoever can act as that account can delete and overwrite every object in both Datasets buckets.
