# Isolated API and worker

Follow the [approval boundaries](../README.md#approval-boundaries) before granting any resource access. Verify that the same green v2 commit includes both APIs #809 and #810 before the first deploy.

This root uses the shared API stack in `v2-fin-observatory`. The API requires authenticated invocation. Only the internal task queue invokes the worker. The API has one to five instances with one CPU and 4 GiB each. The worker has one to four with two CPUs and 6 GiB each. Even with publication paused, applying this plan incurs charges. Obtain approval before applying any paid resources or copying data.

## Read-only replay

Run `terraform validate`, `terraform test`, and `bash tests/readonly.sh` after initialising the modules. The last check inspects the rendered mock plans with the actual replay file. It exercises both memo settings and `consumers.tfvars`, and checks every dev grant, the builders' dev database and connection, and the generation references.

1. Use the v2 platform and the application stores from the DCP replay plan. Confirm the v2 SQL attachment and DNS name. Supply the approved provider versions through the two v2 Secret Manager references below before the workloads start. Keep access temporary and account for usage in dev. Keep the v2 invoker list empty unless a specific caller has approval.
2. Plan with `-var-file=readonly.tfvars` and the real v2 platform outputs. Confirm all application data, jobs, and buckets remain in v2. On the private dev mixer, grant invocation to the API, worker, search catalogue job, and both builders, and revision reads to the API, worker, and graph release job. Grant the graph release job `roles/spanner.databaseReader` on `dfo-dev-dc-db`. Grant the origin catalogue job the same role, `roles/spanner.viewer` on `dfo-dev-dc-instance`, `roles/bigquery.connectionUser` on `dfo_dev_dc_spanner_connection`, and `roles/bigquery.jobUser` on `dev-fin-observatory`, where its queries run. Confirm there is no other dev grant. Apply only the reviewed plan.
3. Before deploying, stage the approved origin build and the graph manifest and parts in the respective v2 buckets. Verify content hashes, formats, and the graph manifest's serving revision against the private mixer at 100% traffic. Publish each `current.json` pointer last. Then run both image verifiers against those pointers. Match the builder and declaration hashes with the dev exclusion list empty, including IATI. Stop on any failure. The deployment workflow tries to build if verification fails, and the v2 jobs then build from dev's Spanner database and mixer. Check that deployment verifies both publications and builds its own search catalogue.
4. Verify migrations, authenticated probes, the worker, and the deployed maintenance image. Refresh the plan with the same file to activate cleanup. Leave all publication schedules paused. Measure with the memo off, then add `-var-file=memo.tfvars` after the same file for the enabled run. Record mixer revision and release identity before and after each run. Discard a comparison if either changed unexpectedly.
5. Omit the memo override to drain. Coordinate a deployment freeze, stop callers, revoke temporary operator invocation, wait for workers, settle claims, empty the memo, and verify cleanup. Keep the read-only file in place. After all rows and claims are settled, add `-var-file=drain.tfvars` last. Review the removal of exactly 13 dev IAM memberships: eight on the mixer, three on Spanner, and two for BigQuery. Verify all three service minimums (API, worker and parser) drop to zero and all schedules pause. Retain both files for subsequent plans. Verify traffic follows the zero-minimum revisions, remove stale candidate tags, and confirm actual instance counts reach zero. Disable temporary provider versions, confirm no traffic remains, and stop the v2 Cloud SQL instance with activation policy NEVER. Freeze platform applies until an approved restart, as the normal plan can restart SQL. Verify the stopped state, retained storage costs, backup expiry, and bucket soft-delete periods. Keep deletion protection until the disposal owner reviews the separate store removal plan. Follow the rollback checks in the [gate record](../README.md#evidence-required-before-measurement).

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

`datasets_backfill_reads_ai_frames` gives `dfo-v2-apis-run` `roles/storage.objectViewer` on `v2-fin-observatory-ai-materialisation-store`, the frame bucket ../ai creates. The cutover rehearsal's `admin cited-frames-gate` and `admin backfill-cited-frames` runs on the maintenance Job read it. No other part of the overlay needs it.

### Operator inputs

Pass these as `TF_VAR_` environment variables on every plan. The plan fails without them.

| Variable                      | Value                                                                                                  |
| ----------------------------- | ------------------------------------------------------------------------------------------------------ |
| `token_verify_keys_version`   | The numeric version of `dfo-v2-token-verify-keys` that holds the public key set                        |
| `datasets_takedown_image`     | The dfo-apis image by digest, from this project's `datacommons` repository, with the takedown commands |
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

The number that ends each printed name is the version. Set `TF_VAR_token_verify_keys_version` on this root to the first and `TF_VAR_token_signing_key_version` on ../website to the second. If the second publish fails, run the block again and use the two versions of the run that completes. The key set it publishes holds the new key alone, so use it for the first pair. A rotation needs a set that also holds the old public key (Visitor token verification, below).

### Order

On a new project, apply ../foundation, ../platform, ../dcp, this root with `readonly.tfvars` alone, ../deploy-identity, ../ai and ../website before turning components on. ../ai and ../website grant their own accounts access to resources this root creates, and ../website reads secrets ../ai creates. Those first two applies set their v2 switches to empty with `-var='harness_v2={}'` and `-var='website_v2={}'`.

To turn components on where all three services run:

1. Publish both key versions (Signing key pair, above). Check that the image the API runs is built from the `v2` branch, and that its deploy ran both stores' migrations.
2. Apply this root with both files. Existing v1 charts, search, datasets and shares keep serving. Component routes answer, and the website and harness do not call them yet.
3. Apply ../website. It signs visitor tokens and serves component pages. Studio still creates v1 charts, so no new chart becomes a component page.
4. Apply ../ai. Studio and the public MCP server create charts as v2 components.

Apply ../website before ../ai. In the other order the harness stores v2 components while the website cannot show or share them. To turn components off, reverse the order. Reverting this root first makes the harness fail its chart calls and the website its component pages.

Account authority takes effect in step 2 for every caller. Both services send their Google ID token in `x-dfo-service-token` with each first-party call, so confirm both run images built from the `v2` branch first. A caller whose image sends only the shared secret loses its publish, pin and refresh grants.

## Dedicated backend prerequisites

Plan after the v2 foundation, platform and DCP roots. Pass the platform outputs `psc_service_attachment_uri` and `dns_name` as `TF_VAR_platform_psc_service_attachment_uri` and `TF_VAR_platform_dns_name`. Check the DCP service name, connection, database, users and bucket names against `env.auto.tfvars`. Use the isolated network and sanitized inputs only.

Supply fresh v2 credentials in Secret Manager. The API and search catalogue read `dfo-v2-apis-gemini-api-key`. The Jev binder reads `dfo-v2-typesafe-api-key`. Start `dfo-v2-apis-principals` with `{"invokers":{}}` unless a specific operator needs access. The deployer has an invoker grant on this service and permission to mint its own ID token for the candidate probe. The public website address uses a reserved invalid domain for rendered links. This plan has no public website or workshop backend.

## Review and activation

1. Run `terraform init -backend=false -lockfile=readonly`, `terraform validate` and `terraform test` for offline checks. The tests mock Google resources. They do not prove IAM access, publication, service startup or latency.
2. With authorized credentials, initialize the GCS backend and review `terraform plan` against the isolated project. The initial plan pauses all schedules on the placeholder image, enables request metrics and keeps the answer memo off. The placeholder containers ignore the graph flags. The first deployment through the protected v2 branch must publish and verify the origin catalogue and graph release before either application starts. Verify an authenticated warm probe and check that both migration jobs passed. Confirm that the maintenance job has the deployed image. Before worker tests, review and apply a fresh plan without `gate.tfvars` to activate cleanup. Verify all three cleanup schedules are running. Daily `sweep` and `age-operations` and the five-minute `sweep-export-claims` stay enabled from that point through measurement and drain. Budget for those executions until shutdown.
3. Review `terraform plan -var-file=gate.tfvars` after publication and before the weekly sample. This starts the graph, origin and render-ahead schedules. Search catalogue builds follow graph publication. Add `-var-file=memo.tfvars` after it for the memo run, and omit it for the comparison with the same schedules. Configuration changes can serve a new revision without running the image deployment probe. Before sending the sample, verify each serving revision with an authenticated probe and check the maintenance image after any failed deploy. Require the deployed lookup p95, per-instance hit and miss counts, and release changes from `scripts/step_one_weekly.sql` in the APIs repository.
4. To end the sample, plan without the gate file. This pauses publication and render-ahead and disables the memo while preserving release access. Drain enabled revisions and verify scheduled cleanup continues until rows and claims are gone. Check the expired row count directly because the job can succeed even when memo cleanup fails. Empty the memo before reverting to an image without cleanup. Keep the migration history intact.

## Visitor token verification

The API runtime reads `/var/run/dfo-tokens/verify-keys.json`, the version of `dfo-v2-token-verify-keys` that `token_verify_keys_version` names, with issuer `https://dfo-v2.tokens.developmentfinance.org` and audience `api.developmentfinance.org`. Keep the old public key in the JWKS during signing key rotation until old tokens expire and any revision that signed them has stopped. Use a distinct key pair and `kid` in each environment.

## Workload grants

`consumers.tfvars` sets `datasets_service_token_audience` to the API's bare Cloud Run origin, for which the website and ai services mint their Google ID token. They send it as `x-dfo-service-token` for the application checks, beside the token Cloud Run IAM checks. Under account authority the ai account holds the publish and refresh grants, and the website account the pin, refresh and `component_accounts` grants. No v2 caller holds the verify or share import grant.

Request logs carry `service_account` and `principal_grants` for each first-party call. After the apply, check that each caller's operations pass and that a call from any other account is refused.

`isolated_service_accounts` names the accounts and grants them no IAM role. The ai and website roots own their accounts' `roles/run.invoker` on this service (`ai_apis_invoker` and `website_apis_invoker`), and the website root owns its account's access to `dfo-v2-token-signing-key`, so each binding has one Terraform owner. A replay account, which no other v2 root holds, would get its invoker role here (`isolated_service_invoker`).

## Component writes and rollback

Rehearse a downgrade to the previous image before enabling account callbacks, executing a withdrawal or admitting writes. On separate isolated copies, delete an account with no components, withdraw a mapped page and create a native component. Pause writes on each copy. Check the rollback refusal after each case, including after cleanup. Verify that the current reader still hides the withdrawn page and that repair still runs.

Get release approval before the first operation that can close this rollback window. Account moves and deletions can record a fence even without component writes. A withdrawal can require the new reader. After any such change, keep compatible readers and recovery workers serving while freezing new writes. Never clear a fence or withdrawal to pass the downgrade check.

To pause durable writes, set `DFO_V2_COMPONENT_WRITES` to `"false"` in `consumers.tfvars` and apply. Leave reads, recovery and takedown on so issued identifiers remain readable and stale work settles. Before an incompatible worker downgrade, confirm there are no pending or running `component_pass` operations.

Keep `consumers.tfvars` on every later plan, the drain included. Dropping it plans the removal of the takedown Job, which `stateless_deletion_protection` refuses.

## Search query parser

`parser_service` in `env.auto.tfvars` declares `dfo-v2-search-parser`, which reads raw_text search queries for the API. It has one to two instances with four CPUs and 4 GiB each. `infra/dfo-dev/apis/README.md` describes the service. It runs dev's image, copied by digest, so both environments read a query with the same model. One instance stays warm until the drain sets `parser_min_instances` to zero.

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

`consumers.tfvars` turns `DFO_TAKEDOWN_COMPONENTS` on, which needs `datasets_takedown_image`, the verified dfo-apis digest, and `datasets_takedown_operators`, the authorized operator groups or users. v2 has no Cloudflare zone, so the Job runs with `DFO_EDGE_PURGE_DATASET_FILES` off and no Cloudflare setting: it withdraws the versions, components and pages, writes the tombstones, logs `dataset_file_purge_skipped` with the version tags, and exits 0 when the rest succeeded. Run `datasets-maintenance admin takedown` or `admin withdraw` with argument overrides on `dfo-v2-datasets-takedown`. The Job uses the runtime DML role in both stores and can replace revoked objects in the two Datasets buckets. Update the digest when the takedown code changes. The API service, the datasets worker and every apis Job that runs the application image carry the whole `v2_settings` map, and `scripts/apis-settings-parity.test.sh` checks that they agree. `DFO_EDGE_PURGE_DATASET_FILES` stays outside the map. Its code default is on, and only the dedicated takedown Job can read the Cloudflare zone credential, so each namespace sets it on the Jobs alone: off on the v2 maintenance Job, on for the production maintenance Job once component takedown is on, and on for the takedown Job in production only.
