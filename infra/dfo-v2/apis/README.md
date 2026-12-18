# Isolated API and worker

Follow the [approval boundaries](../README.md#approval-boundaries) before granting any resource access. Verify that the same green v2 commit includes both APIs #809 and #810 before the first deploy.

This root uses the shared API stack in `v2-fin-observatory`. The API requires authenticated invocation. Only the internal task queue invokes the worker. The API has one to five instances with one CPU and 4 GiB each. The worker has one to four with two CPUs and 6 GiB each. Even with publication paused, applying this plan incurs charges. Obtain approval before applying any paid resources or copying data.

## Read-only replay

Run `terraform validate`, `terraform test`, and `bash tests/readonly.sh` after initialising the modules. The last check inspects the rendered mock plans with the actual replay file. It exercises both memo settings and checks every dev grant, the builders' dev database and connection, and the generation references.

1. Use the v2 platform and the application stores from the DCP replay plan. Confirm the v2 SQL attachment and DNS name. Supply the approved provider versions through the two v2 Secret Manager references below before the workloads start. Keep access temporary and account for usage in dev. Keep the v2 invoker list empty unless a specific caller has approval.
2. Plan with `-var-file=readonly.tfvars` and the real v2 platform outputs. Confirm all application data, jobs, and buckets remain in v2. On the private dev mixer, grant invocation to the API, worker, search catalogue job, and both builders, and revision reads to the API, worker, and graph release job. Grant the graph release job `roles/spanner.databaseReader` on `dfo-dev-dc-db`. Grant the origin catalogue job the same role, `roles/spanner.viewer` on `dfo-dev-dc-instance`, `roles/bigquery.connectionUser` on `dfo_dev_dc_spanner_connection`, and `roles/bigquery.jobUser` on `dev-fin-observatory`, where its queries run. Confirm there is no other dev grant. Apply only the reviewed plan.
3. Before deploying, stage the approved origin build and the graph manifest and parts in the respective v2 buckets. Verify content hashes, formats, and the graph manifest's serving revision against the private mixer at 100% traffic. Publish each `current.json` pointer last. Then run both image verifiers against those pointers. Match the builder and declaration hashes with the dev exclusion list empty, including IATI. Stop on any failure. The deployment workflow tries to build if verification fails, and the v2 jobs then build from dev's Spanner database and mixer. Check that deployment verifies both publications and builds its own search catalogue.
4. Verify migrations, authenticated probes, the worker, and the deployed maintenance image. Refresh the plan with the same file to activate cleanup. Leave all publication schedules paused. Measure with the memo off, then add `-var-file=memo.tfvars` after the same file for the enabled run. Record mixer revision and release identity before and after each run. Discard a comparison if either changed unexpectedly.
5. Omit the memo override to drain. Coordinate a deployment freeze, stop callers, revoke temporary operator invocation, wait for workers, settle claims, empty the memo, and verify cleanup. Keep the read-only file in place. After all rows and claims are settled, add `-var-file=drain.tfvars` last. Review the removal of exactly 13 dev IAM memberships: eight on the mixer, three on Spanner, and two for BigQuery. Verify all three service minimums (API, worker and parser) drop to zero and all schedules pause. Retain both files for subsequent plans. Verify traffic follows the zero-minimum revisions, remove stale candidate tags, and confirm actual instance counts reach zero. Disable temporary provider versions, confirm no traffic remains, and stop the v2 Cloud SQL instance with activation policy NEVER. Freeze platform applies until an approved restart, as the normal plan can restart SQL. Verify the stopped state, retained storage costs, backup expiry, and bucket soft-delete periods. Keep deletion protection until the disposal owner reviews the separate store removal plan. Follow the rollback checks in the [gate record](../README.md#evidence-required-before-measurement).

## Consumer mounts

`consumers.tfvars` mounts the `/v2` service, datasets, jobs and search routes that the four consumers call. It also turns on identity version 2, which declares `POST /v2/datasets`, keeping, which lets a share write dispatch its pass job, and the five-minute `recover` tick. Every other setting stays off. Layer it after `readonly.tfvars` and apply it with the ai and website roots. Each overlay restates the whole `v2_settings` map, so the last file layered sets every key, and `consumers.tfvars` and `memo.tfvars` do not combine.

## Dedicated backend prerequisites

Plan after the v2 foundation, platform and DCP roots. Pass the platform outputs `psc_service_attachment_uri` and `dns_name` as `TF_VAR_platform_psc_service_attachment_uri` and `TF_VAR_platform_dns_name`. Check the DCP service name, connection, database, users and bucket names against `env.auto.tfvars`. Use the isolated network and sanitized inputs only.

Supply fresh v2 credentials in Secret Manager. The API and search catalogue read `dfo-v2-apis-gemini-api-key`. The Jev binder reads `dfo-v2-typesafe-api-key`. Start `dfo-v2-apis-principals` with `{"invokers":{}}` unless a specific operator needs access. The deployer has an invoker grant on this service and permission to mint its own ID token for the candidate probe. The public website address uses a reserved invalid domain for rendered links. This plan has no public website or workshop backend.

## Review and activation

1. Run `terraform init -backend=false -lockfile=readonly`, `terraform validate` and `terraform test` for offline checks. The tests mock Google resources. They do not prove IAM access, publication, service startup or latency.
2. With authorized credentials, initialize the GCS backend and review `terraform plan` against the isolated project. The initial plan pauses all schedules on the placeholder image, enables request metrics and keeps the answer memo off. The placeholder containers ignore the graph flags. The first deployment through the protected v2 branch must publish and verify the origin catalogue and graph release before either application starts. Verify an authenticated warm probe and check that both migration jobs passed. Confirm that the maintenance job has the deployed image. Before worker tests, review and apply a fresh plan without `gate.tfvars` to activate cleanup. Verify all three cleanup schedules are running. Daily `sweep` and `age-operations` and the five-minute `sweep-export-claims` stay enabled from that point through measurement and drain. Budget for those executions until shutdown.
3. Review `terraform plan -var-file=gate.tfvars` after publication and before the weekly sample. This starts the graph, origin and render-ahead schedules. Search catalogue builds follow graph publication. Add `-var-file=memo.tfvars` after it for the memo run, and omit it for the comparison with the same schedules. Configuration changes can serve a new revision without running the image deployment probe. Before sending the sample, verify each serving revision with an authenticated probe and check the maintenance image after any failed deploy. Require the deployed lookup p95, per-instance hit and miss counts, and release changes from `scripts/step_one_weekly.sql` in the APIs repository.
4. To end the sample, plan without the gate file. This pauses publication and render-ahead and disables the memo while preserving release access. Drain enabled revisions and verify scheduled cleanup continues until rows and claims are gone. Check the expired row count directly because the job can succeed even when memo cleanup fails. Empty the memo before reverting to an image without cleanup. Keep the migration history intact.

## Visitor token verification

Publish the environment's public ES256 JWKS out of band to `dfo-v2-token-verify-keys`. Set `token_verify_keys_version` to its numeric version. The API runtime reads `/var/run/dfo-tokens/verify-keys.json` with issuer `https://dfo-v2.tokens.developmentfinance.org` and audience `api.developmentfinance.org`. Keep the old public key in the JWKS during signing key rotation until old tokens expire and any revision that signed them has stopped. Use a distinct key pair and `kid` in each environment.

## Workload grants

Set `datasets_service_token_audience` to the bare Cloud Run API origin used by callers to mint their Google ID token. The website, AI and replay clients forward the token as `x-dfo-service-token` for application checks as well as using Cloud Run IAM. While `v2_settings.DATASETS_PRINCIPAL_SOURCE` is `secret`, compare each allowed caller and operation against `service_account` and `principal_grants` in request logs. Include publish, pin, live refresh, verify and share import wherever those callers are deployed. Record successful comparisons and a refusal for the wrong caller before switching authority to `account`. Legacy bearer mounts remain available during rollback. The `component_accounts` grant requires account mode and is exclusive to the website workload.

## Step 6 component rehearsal

Use the native v2 configuration with `-var-file=step6.tfvars` after the readonly replay is drained. Apply Datasets 1020 and 1021 and Presentation 1000–1004 and use candidate images that understand those migrations. Confirm the Step 4 and Step 5 settings and deployments before opening components. Publish a v2-only verifier version and supply `token_verify_keys_version`, an isolated website workload in `isolated_service_accounts.website` and the matching `datasets_service_token_audience`. Supply `dfo_public_site_url` if a rehearsal gateway serves rendered links. This overlay enables Graph and component readers, the takedown walk, and the recover and daily reconcile ticks. Maintenance always disables edge purge in v2.

`isolated_service_accounts` accepts no account while `use_dev_mixer` is true, so it stays empty for the whole read-only replay. The ai and website stacks grant their own runtime accounts `roles/run.invoker` on the API service (`ai_apis_invoker` and `website_apis_invoker`), and this stack grants every account in `isolated_service_accounts` the same role (`isolated_service_invoker` in `principal_accounts.tf`). Registering the ai or website account here therefore gives one IAM binding two Terraform owners, and destroying either resource removes that caller's access.

The isolated gateway uses this project's `dfo-v2-token-signing-key` version as `DFO_TOKEN_SIGNING_KEY`, with the same issuer and audience as the API verifier. Set its `SEARCH_API_BASE` to the Cloud Run API origin and enable `V2_VISITOR_TOKENS_ENABLED` before the consumer flags. After account authority is verified, `V2_COMPONENT_ACCOUNTS_ENABLED` runs the lifecycle operations. Use `V2_VERSIONS_ENABLED` for the gateway and `V2_GRAPH_ENABLED` and `V2_COMPONENTS_ENABLED` for their readers. A gateway is a rehearsal prerequisite supplied separately.

Rehearse a downgrade to the previous image before enabling account callbacks, executing a withdrawal or admitting writes. On separate isolated copies, delete an account with no components, withdraw a mapped page and create a native component. Pause writes on each copy. Check the rollback refusal after each case, including after cleanup. Verify that the current reader still hides the withdrawn page and that repair still runs.

Get release approval before the first operation that can close this rollback window. Account moves and deletions can record a fence even without component writes. A withdrawal can require the new reader. After any such change, keep compatible readers and recovery workers serving while freezing new writes. Never clear a fence or withdrawal to pass the downgrade check.

Compare available grants with the secret-based callers before setting `DATASETS_PRINCIPAL_SOURCE` to `account`, which `step6-writes.tfvars` does. Confirm token issuance, account operations, both store migrations, a worker round trip, repair and the takedown walk before layering `-var-file=step6-writes.tfvars`. Confirm the owner of a keyed SDK create through the gateway. Pause durable writes by dropping the writes overlay before draining the workers. Leave reads, recovery and takedown on so issued identifiers remain readable and stale work settles. Before an incompatible worker downgrade, confirm there are no pending or running `component_pass` operations.

## Search query parser

`parser_service` in `env.auto.tfvars` declares `dfo-v2-search-parser`, which reads raw_text search queries for the API. It has one to two instances with four CPUs and 4 GiB each. `infra/dfo-dev/apis/README.md` describes the service. It runs dev's image, copied by digest, so both environments read a query with the same model. One instance stays warm until the drain sets `parser_min_instances` to zero.

The service needs its image and the image needs the repository, so the first bring-up takes two applies. Pass the overlay files the environment is running with to both, `-var-file=readonly.tfvars` while it serves the read-only replay. `dfo-v2-apis` must already run a dfo-apis build that reads `SEARCH_PARSER_SERVICE_URL`.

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

Set `datasets_takedown_image` to the verified dfo-apis digest and `datasets_takedown_operators` to the authorized operator groups or users before setting `v2_settings.DFO_TAKEDOWN_COMPONENTS` to `true`. Run `datasets-maintenance admin takedown` or `admin withdraw` with argument overrides on `dfo-v2-datasets-takedown`. The Job uses the runtime DML role in both stores and can replace revoked objects in the two Datasets buckets. Update the digest when the takedown code changes. The API service, the datasets worker and every apis Job that runs the application image carry the whole `v2_settings` map, and `scripts/apis-settings-parity.test.sh` checks that they agree. `DFO_EDGE_PURGE_DATASET_FILES` stays outside the map. Its code default is on, and only the dedicated takedown Job can read the Cloudflare zone credential, so each namespace sets it on the Jobs alone: off on the v2 maintenance Job, on for the production maintenance Job once component takedown is on, and on for the takedown Job in production only.
