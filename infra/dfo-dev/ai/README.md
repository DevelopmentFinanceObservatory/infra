# ai — the DFO AI service

One Cloud Run service, `dfo-dev-ai`, running the `ai` repo's image: the agent harness with the search-mcp and analysis-mcp servers mounted in-process. The service consolidation rationale lives in that repo's `docs/architecture.md`.

The service is defined via the reusable `../../modules/cloud-run-service` module (see that module's README) — a dedicated runtime service account, scaling config, and env vars/secrets.

## Model credentials

The service reads `GOOGLE_API_KEY` from the process environment (google-adk's underlying `google-genai` client bypasses `ai`'s own settings classes for this). This stack wires that env var to the Secret Manager secret `var.gemini_api_key_secret_id` names. Dev sets `dfo-dev-ai-gemini-api-key`, a key from `dev-fin-observatory` that only this service uses. Prod sets `dfo-prod-ai-gemini-api-key`, a key from `gen-lang-client-0530528735`, the AI Studio project that holds every prod Gemini key. Gemini rate limits and budgets apply per project, so a key shares its project's quota and budget with the other keys there. Cloud Monitoring's `serviceruntime.googleapis.com/api/request_count`, grouped by `credential_id`, splits requests by key. Terraform does not manage that secret. This stack references it through a `data "google_secret_manager_secret"` source. The runtime service account is granted `roles/secretmanager.secretAccessor` scoped to only that one secret, plus each secret in `var.gemini_api_key_retained_secret_ids`, which names secrets a previous revision still mounts so it can start instances and take rollback traffic. Dev lists `dfo-dev-gemini-api-key`, the key every dev caller shared before; empty the list once the rollback window passes. Prod leaves it empty.

## data-mcp environment

This stack sets two variables, `DFO_APIS_URL` and `DFO_SITE_ORIGIN`, for the data-mcp component mounted inside the harness. data-mcp holds `/api/search` and `/api/datasets` as path-prefix constants to append to `DFO_APIS_URL`. Unset, `DFO_APIS_URL` falls back to `http://localhost:8083` — an address nothing listens on inside this container. It is wired to the `dfo-dev-apis` Cloud Run service via `var.dfo_apis_url`, a bare host with no path suffix.

`var.dfo_apis_url` reaches this stack as a plain value in `env.auto.tfvars`, copied from the `apis` stack's `service_url` output rather than read via `terraform_remote_state` — the same rationale the `apis` stack records for its own cross-stack values — so a plan here never depends on that stack having applied.

`DFO_SITE_ORIGIN` is the website's public origin with no path, set from `var.site_origin`. Its value is the `dfo-dev-website-staging` origin. data-mcp builds the artifact links it hands to models from it, and the website proxies those links to the apis service. The service fails to start without it. It reaches this stack as a plain value in `env.auto.tfvars`, copied from the `website` stack's `website_url`, for the same no-dependency-on-apply reason as `var.dfo_apis_url`.

`google_cloud_run_v2_service_iam_member.ai_apis_invoker` in `main.tf` grants the runtime service account `roles/run.invoker` on the apis service, named by `var.apis_service_name`, a plain value copied from the `apis` stack's `service_name` output. The harness sends an ID token as that account on its calls to `DFO_APIS_URL`; see "Caller authentication" in the `apis` stack's README.

`DATA_MCP_URL` and `ANALYSIS_MCP_URL`, which the harness also reads, stay unset. The harness derives both from `PORT` and reaches the two MCP servers over in-container loopback, which is the address this single-service topology wants.

## presentation-mcp environment

`PRESENTATION_PUBLIC_URL` is the browser-reachable prefix for presentation-mcp, set from `var.presentation_public_url`. Its value is the `dfo-dev-website-staging` origin plus `/mcp/presentation`. The website forwards `/mcp/presentation/theme-*.css` to this service's per-server mount, and the app views load their theme stylesheet through that URL. The service fails to start without it. It reaches this stack as a plain value in `env.auto.tfvars`, copied from the `website` stack's `website_url`, for the same no-dependency-on-apply reason as `var.dfo_apis_url`.

## analysis-mcp environment

The service receives `FRAME_STORE_BUCKET`, the name of the bucket for content-addressed analysis frames. The runtime service account can create and read objects. The bucket has no age rule, because a derived frame's object holds the only copy of its op-spec. The ai service does not yet write analysis frames to the bucket.

## Studio tool transport

`studio_tool_transport` sets `STUDIO_TOOL_TRANSPORT`, which dev sets to `in_process`. Studio's planner, compiler and approved-plan execution then call data-mcp and analysis-mcp inside the harness process (`harness.agents.build_studio_surface`). Direct search and fetch (`harness.mcp_client`'s resolver and executor), live refresh and the background mint admission call the same servers over loopback HTTP on the in-container mounts. Null leaves the variable unset, and the harness uses `loopback` for every path. The harness refuses `in_process` at startup unless `DATA_MCP_URL` and `ANALYSIS_MCP_URL` name its own loopback mounts, which holds because the stack leaves both unset.

The stack also sets `STUDIO_ENGINE` to `orchestrator`. No harness setting reads that variable, so its value changes nothing.

## Ownership split with the `ai` repo

This stack owns the service _definition_. The `ai` repo's CI owns the _image_, updating it with image-only `gcloud run services update` calls. The module's `lifecycle.ignore_changes` on the container image is what makes that work without every `apply` reverting to the bootstrap placeholder image (`gcr.io/cloudrun/hello`). The module README has details.

## APIs

`run.googleapis.com`, `iam.googleapis.com`, and `secretmanager.googleapis.com` are already enabled project-wide by the `foundation` and `dcp` stacks, so this stack declares no `google_project_service` resource for them. `network.tf` declares one exception, `dns.googleapis.com`, for the PSC network's private zone.

## Private network path to Postgres

`network.tf` instantiates `../../modules/consumer-psc-network` on `10.100.4.0/24`, the next free `/24` for a `dfo-dev` consumer. The shared Cloud SQL instance in the `platform` stack binds to no VPC and instead publishes a Private Service Connect service attachment, so reachability is each consumer's own resource. `apis` and `website` already own one of these. `var.platform_psc_service_attachment_uri` and `var.platform_dns_name`, declared in `network.tf` itself, are plain values in `env.auto.tfvars` copied from that stack's outputs, the same copy-by-hand convention every cross-stack value in this repo follows, so this stack's plan never depends on `platform` having applied. `module.ai_service` takes `vpc_access` from the module's `network_id`/`subnetwork_id` outputs, giving the service direct VPC egress onto that subnet, hardcoded to `PRIVATE_RANGES_ONLY` with no NAT gateway.

## ADK session store

`session_store.tf` gives the harness's `DatabaseSessionService` a database on the shared Cloud SQL instance, `ai-sessions`, and one IAM database user for it, the runtime service account itself, the same identity `module.ai_service` runs as. ADK owns its schema end to end. `prepare_tables` runs SQLAlchemy `create_all` over the same connection the service reads and writes with. The one identity serves the harness and creates its own tables, unlike the `apis` stack's split between a runtime and a migration-runner identity for the datasets database. The runtime user holds `roles/cloudsql.client`, a login-only custom role (`cloudsql.instances.login`/`.get`, deliberately without `cloudsql.instances.executeSql`, the same reasoning `apis/datasets_access.tf` records), and CONNECT on the `ai-sessions` database with PUBLIC's default CONNECT revoked, plus USAGE and CREATE on that database's `public` schema so `create_all` can build its tables there.

Three env vars carry this to the service: `SESSION_STORE_INSTANCE_CONNECTION_NAME` (`var.platform_postgres_connection_name`, a plain value copied from the `platform` stack's `connection_name` output), `SESSION_STORE_DATABASE` (`google_sql_database.ai_sessions.name`), and `SESSION_STORE_RUNTIME_DB_USER` (`google_sql_user.ai_sessions_runtime.name`). The connector authenticates this identity over IAM, so there is no password var to mount. This database holds only what ADK's own `create_all` creates, which is what keeps a self-migrating schema safe to host.

`module.ai_service`'s `readiness_dependencies` lists the ids of the two `roles/cloudsql.client`/login-role grants and the two `google_sql_provision_script` resources above, so the revision is created only after those four apply. That orders Terraform's own apply. IAM grant propagation and the runtime user's first successful login still happen on Google's own schedule after the apply, independent of Terraform, which is what the harness's own startup retry on `prepare_tables` covers.

## Instance cap

`module.ai_service` sets `service_max_instances = 2`, a combined ceiling across every revision receiving traffic (see the module README's "Service-level instance cap" section for the mechanism). An old revision still draining SSE streams keeps its pool through a rollout, so up to four instances can hold connections at once. Each instance holds the harness's session-store pool (`session_store_pool_size=2, session_store_max_overflow=0`) and its card-lineage pool (`pool_size=3, max_overflow=0`, `_LINEAGE_POOL` in `harness/db/engine.py`), 5 connections in all, so four instances use at most 20, the 20 the `platform` stack's `max_connections` comment reserves for `ai`.

## Studio API token

`studio_token.tf` generates the shared bearer secret the harness's studio routes compare requests against (`harness.auth` in the `ai` repo), stores it as `dfo-dev-studio-api-token`, and mounts it on the service as `STUDIO_API_TOKEN`. Until that mount reaches a running revision, the harness accepts any non-empty bearer token and logs `STUDIO AUTH IS OPEN` at startup, on a public URL, so this is a gap being closed rather than a feature being added.

This is the interim scheme: #12's settled end-state for proxy-to-harness auth is a service-to-service ID token from the website proxy, with this service coming off public access, and this secret retires when that lands. The website services get their own mount of this secret in a later PR, once the proxy code reads it; humans who call the studio routes directly are granted read on this one secret through the principals secret's `studio_token_readers` object (see "Principals secret" below; dev lists one group, so membership is managed in the group), and fetch it with `just studio-token`. Rotation is bumping `studio_api_token_version`: the replacement version is created before the old one is destroyed, and the service's mount pins the version number rather than `latest`, so the same apply rolls a revision onto the new token and warm and new instances can never disagree.

## MCP API token

`mcp_token.tf` generates the shared bearer secret the harness's MCP mounts (`/mcp/data`, `/mcp/analysis`, `/mcp/presentation`) compare requests against, stores it as `dfo-dev-mcp-api-token`, and mounts it on the service as `MCP_API_TOKEN`. Unset, the harness mints a random token at startup for its own in-process clients only, so this mount is what lets callers outside the process — including the out-of-repo e2e test daemon that points at this service's deployed URL — reach the MCP mounts instead of drawing a `401`. Health routes are unaffected either way. The bearer gate on the three mounts lives in the ai repository's harness, which reads this variable.

Humans who call the MCP mounts directly, and whoever configures the e2e test daemon, are granted read on this one secret through the principals secret's `mcp_token_readers` object. Rotation is bumping `mcp_api_token_version`: the replacement version is created before the old one is destroyed, and the service's mount pins the version number rather than `latest`, so the same apply rolls a revision onto the new token and warm and new instances can never disagree.

## Principals secret

The studio and MCP token readers live in the Secret Manager secret `<namespace>-ai-principals` (`dfo-dev-ai-principals` here, `dfo-prod-ai-principals` in prod). Each environment needs it, and an environment with no readers of a kind holds an empty object for it. Both objects hold people, each `group:` or `user:` followed by an address. A service account gets its own Terraform resource in the stack that owns it, as [`infra/modules/principals-secret/README.md`](../../modules/principals-secret/README.md) states:

```json
{
  "studio_token_readers": {"testers": "group:testers@example.org"},
  "mcp_token_readers": {}
}
```

To create the secret, follow "Writing the secret" in [`infra/modules/principals-secret/README.md`](../../modules/principals-secret/README.md), with `dev-fin-observatory` and `dfo-dev-ai-principals`. To change its members, run `scripts/bootstrap-principals.sh edit dev-fin-observatory dfo-dev-ai-principals`. Then dispatch the apply with `--ref dev` and `stack=ai`. That page also states the rules the secret must meet, the relabel order, and the `removed` block that moved the studio grant off member-keyed state.

## Datasets first-party principal

This stack reads, rather than creates, the shared bearer value the Datasets publish door on `dfo-dev-apis` compares the `x-dfo-principal` header against: `var.datasets_first_party_principal_secret_id`, a plain value copied from the secret id `../apis/datasets_first_party_principal.tf` creates and pins its own mount to, not a `data "google_secret_manager_secret"` lookup — that would resolve against live state at plan time, and this stack's plan must not depend on the `apis` stack having applied first. See that stack's README for the interim framing and the exposure this value narrows but does not close. The pin door reads a separate value, generated in `../apis/datasets_pin_principal.tf`, that this stack does not mount or call. This stack mounts `DATASETS_FIRST_PARTY_PRINCIPAL`, which the harness's `PlatformAssembler` sends on the one outbound call that needs it, publishing an analysis frame to the Datasets API. Unset, that call refuses locally with `publish_not_configured` before it reaches the network.

The mount here reads `latest` rather than a pinned version, since this stack does not own the version resource. Rotating the secret in `apis` deletes the old version once the new one exists, but that apply rolls only the `apis` service; a running `ai` instance keeps whatever value it read at startup regardless of what Secret Manager now holds, and the next publish call through `PlatformAssembler` would then carry a value the door no longer accepts. Rolling this service — an image-only deploy, or a `terraform apply` here that changes the service — is what picks up the new version; a `terraform apply` with no other change is a no-op and creates no new revision.

## Live-refresh principal

`LIVE_REFRESH_PRINCIPAL` is the bearer value `POST /api/studio/refresh` compares the `Authorization: Bearer` header against. That endpoint redraws a derived card for a live Studio share without a conversation or a model, and the website calls it. The service and the price key rewrite Job also send it to dfo-apis, as `x-dfo-principal`, to import version 1 datasets. It is separate from `STUDIO_API_TOKEN`. Unset or empty, the endpoint refuses every caller and no version 1 dataset is imported.

The secret is created and rotated in the `apis` stack, as `dfo-dev-live-refresh-principal`. This stack reads it through `var.live_refresh_principal_secret_id`, a plain value copied from that stack's secret id, because a `data "google_secret_manager_secret"` lookup would fail this stack's plan whenever the `apis` stack had not yet created the secret. When both stacks change in one merge, `apply.yml` applies `apis` first, since it lists `apis` as a producer stack.

The mount reads `latest`, so a rotation in `apis` reaches a running instance only on a new revision, which an image-only deploy or a `terraform apply` here that changes the service creates.

## Caller principal

`DFO_CALLER_PRINCIPAL` is the value analysis-mcp sends as `x-dfo-caller-principal` on each analysis runner call, and presentation-mcp on each card an external `/mcp` client creates or revises, beside the `x-dfo-caller` the website names that client by. `dfo-apis` then counts the client's own allowance. Unset, neither header is sent, runner calls carry no client, and every external client's cards spend the one allowance of this service's address.

The secret is created and rotated in the `apis` stack, as `dfo-dev-caller-principal`. This stack reads it through `var.caller_principal_secret_id`, the same plain-value pattern as `var.live_refresh_principal_secret_id` above, and the mount reads `latest` with the same rollout caveat.

## Langfuse tracing

The harness exports traces to Langfuse Cloud EU when `LANGFUSE_PUBLIC_KEY`, `LANGFUSE_SECRET_KEY` and `LANGFUSE_BASE_URL` are all set. This stack mounts the first two from the existing `dfo-dev-langfuse-public-key` and `dfo-dev-langfuse-secret-key` Secret Manager secrets, which are not terraform-managed and are referenced through `data "google_secret_manager_secret"` sources like the Gemini key. `LANGFUSE_BASE_URL` is set to `https://cloud.langfuse.com`, the region the keys belong to. `LANGFUSE_TRACING_ENVIRONMENT` is set to `dfo-dev-ai`, so deployed traces filter apart from a local harness's, which export under Langfuse's default environment. The module grants the runtime service account `roles/secretmanager.secretAccessor` on each of the two secrets, in the same project as the service.

Both mounts read `latest`, since this stack does not own the version resources. Cloud Run resolves `latest` when an instance starts, so after a key rotation warm instances keep the key they started with. A rollout replaces them: an image-only deploy from `ai`'s CI, or a `terraform apply` here that changes the service.

After a rollout, `curl <service-url>/status/telemetry` returns `{"telemetry": "langfuse"}` when tracing is on. `off` means one of the three variables is missing or empty, or tracing is disabled, and the startup log says which. Google Frontend answers `/healthz` on Cloud Run, so use `/status/telemetry`.

A rejected key pair leaves the state `langfuse`. The harness's startup credentials check logs a warning. Traces are accepted once the secret holds a valid pair and the service is rolled. They appear in the Langfuse project under the environment `dfo-dev-ai`.

## Jev key

With `DFO_JEV_API_KEY` set, the harness asks Jev for three things: the outline of the card a Studio question is likely to draw, a Studio session's title, and the order of the public MCP's `Next:` lines. When the key is unset or Jev fails, Studio draws no outline and gives no title, and the lines go unranked. This stack mounts it from the `dfo-dev-ai-typesafe-api-key` Secret Manager secret, which is not terraform-managed and is referenced through a `data "google_secret_manager_secret"` source like the Gemini key. It is a separate key from the `apis` stack's `dfo-dev-typesafe-api-key`, so the two services' usage and rotation stay apart. The v2 environment's harness mounts this secret too (`jev_secret` in ../../dfo-v2/ai). The module grants the runtime service account `roles/secretmanager.secretAccessor` on it. The mount reads `latest`, so a rotated key reaches the service on its next rollout.

## Langfuse export

`langfuse_export.tf` builds the Cloud Run Job `<namespace>-langfuse-export`, which runs `python -m harness.langfuse_export` from the dfo-ai image every hour and loads Langfuse observation rows into the BigQuery dataset `langfuse_export` (EU multi-region). Each run replaces one partition per UTC day, from the latest loaded day minus one through today, and an empty table backfills from 2026-10-05. The job creates its own `observations` table; Terraform owns the dataset and its grants only. The dfo-ai repo's `deploy/README.md` describes the job's settings and its `--check-day` mode.

Every resource in the file has count 0 unless `var.langfuse_export_enabled` is true, which only `infra/dfo-prod/ai/env.auto.tfvars` sets, so dfo-dev creates none of it.

The job runs as its own service account, which holds `roles/bigquery.jobUser` on the project, `WRITER` on the dataset through `google_bigquery_dataset_access`, and `roles/secretmanager.secretAccessor` on the two Langfuse secrets the service mounts. The dataset has no `access` blocks, since they would make its ACL authoritative and drop the grants that `google_bigquery_dataset_access` resources add here and in the telemetry stack. `LANGFUSE_EXPORT_ENVIRONMENT` is the service's `LANGFUSE_TRACING_ENVIRONMENT`, so the job reads deployed traces only.

The Job bootstraps from the image the service runs and ignores later image changes. dfo-ai's deploy workflow moves it to each new image with `gcloud run jobs update`, as the deployer, which holds `roles/run.developer` on the Job and `roles/iam.serviceAccountUser` on its service account. That step runs only when the `JOB_LANGFUSE_EXPORT` variable is set in dfo-ai's GitHub Environment, which `scripts/handoff.sh` writes in dfo-prod alone (see "Handoff after `apply`"). A dedicated scheduler account holds `roles/run.invoker` on the Job alone. Executions have a 30-minute timeout, which also keeps one from overlapping the next trigger, and no retry, since the next hourly run reads the same window again.

## Harness maintenance jobs

`harness_maintenance_jobs.tf` builds four Cloud Run Jobs for dfo-ai's one-off conversation tools, one per module, in every environment. The dfo-ai repo's `deploy/README.md` gives each tool's modes, output and exit codes. An execution with no overrides writes nothing anywhere: each Job's default is its tool's read-only or rolled-back mode, or `--help` for the price key rewrite and the cited-frames export.

| Job                                  | Default command                                                  | Arguments an operator passes                                                                                                                                                        |
| ------------------------------------ | ---------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `<namespace>-ai-plan-rewrite`        | `python -m harness.db.plan_rewrite --count`, read-only           | `-m,harness.db.plan_rewrite` for the dry run; `-m,harness.db.plan_rewrite,--apply`; `-m,harness.db.plan_rewrite,--drop-backup`                                                      |
| `<namespace>-ai-price-key-rewrite`   | `python -m harness.db.price_key_rewrite --help`, usage only      | `-m,harness.db.price_key_rewrite` for the dry run, which rolls back ai's own rows and still imports each version 1 dataset into dfo-apis; `-m,harness.db.price_key_rewrite,--apply` |
| `<namespace>-ai-conversion-restore`  | `python -m harness.db.conversion_restore`, a dry run rolled back | `-m,harness.db.conversion_restore,--apply`                                                                                                                                          |
| `<namespace>-ai-cited-frames-export` | `python -m harness.cited_frames_export --help`, usage only       | `-m,harness.cited_frames_export,--bucket,<project>-ai-materialisation-store`, which writes one new object                                                                           |

An execution's `--args` replace the default arguments whole, so they restate the module: `gcloud run jobs execute JOB --region=REGION --project=PROJECT --wait --args=-m,harness.db.price_key_rewrite,--apply`. `--conversation PK` limits the three database tools. The price key rewrite converts each version 1 dataset through dfo-apis at `DFO_APIS_URL`, in a dry run too, so an operator runs even its dry run on purpose. It reads `LIVE_REFRESH_PRINCIPAL` from the secret the service mounts ("Live-refresh principal"), since dfo-apis imports a version 1 dataset only for its holder. The cited-frames export writes `exports/conversation-frames/v1/<timestamp>.jsonl` to the frame bucket, the bucket dfo-apis' `admin cited-frames-gate --ai-bucket` and `admin backfill-cited-frames` read.

Every Job runs as the service's runtime account, over the service's PSC network with private-ranges-only egress, with the service's three `SESSION_STORE_*` settings. The session database admits only that account's IAM login, and its `roles/storage.objectCreator` on the frame bucket covers the export, so the tools need no further grant. Executions have a 30-minute timeout, and every Job sets `max_retries = 0`, so a failed task never reruns on its own. The tools report partial outcomes by exit status, and `plan_rewrite --drop-backup` exits 3 when its table lock is not granted, meaning busy: the operator reads the summary and runs the execution again, and an automatic retry would repeat an `--apply` or `--drop-backup` passed once.

The Jobs are created on `var.harness_maintenance_job_image`, or on the image the service reports running when it is null, and ignore later image changes. The price key rewrite, conversion restore and cited-frames export Jobs fail on a missing module until their image is a dfo-ai v2 release: dfo-ai `main` and `dev` hold only `harness.db.plan_rewrite`. dfo-ai's deploy workflow moves the Jobs that the `JOBS_HARNESS_MAINTENANCE` variable of its GitHub Environment names, before it moves the service, when the commit holds `harness.db.conversion_restore`. `scripts/handoff.sh` writes that variable in dfo-prod alone, from the `harness_maintenance_job_list` output, and the deployer holds `roles/run.developer` on each Job in every environment. A Job the variable names and the deployer cannot update fails the deploy. Where the variable is unset, point each of those three Jobs at a v2 release image before it first runs, with `gcloud run jobs update JOB --image=IMAGE --region=REGION --project=PROJECT`. The same command runs a release's tools beside a service that still runs the previous image. Terraform never executes or schedules these Jobs.

`var.adopt_hand_made_plan_rewrite_job` imports the `<namespace>-ai-plan-rewrite` Job that dfo-ai's README creates with `gcloud run jobs deploy`. Both environments' `env.auto.tfvars` set it, since both hold that Job. The first apply updates the adopted Job in place and changes its default arguments to `-m harness.db.plan_rewrite --count`.

Before the first apply in each environment, compare the plan's diff for `google_cloud_run_v2_job.harness_maintenance["plan-rewrite"]` with `gcloud run jobs describe <namespace>-ai-plan-rewrite --region=REGION --project=PROJECT`. Do it for dev and prod separately, since the two Jobs were made by hand. The managed Job sets `max_retries = 0`, a 1800 s timeout, 1 vCPU and 1 GiB, the service's PSC network as a self-link with `PRIVATE_RANGES_ONLY` egress, exactly the three `SESSION_STORE_*` environment variables, and no labels. `gcloud run jobs deploy` defaults to three retries and a 600 s timeout. The apply removes any environment variable the hand-made Job carries beyond those three, so check that none of them is one an operator relies on. Check every attribute in the diff: retries, timeout, env and labels, as well as args, memory and network.

## Handoff after `apply`

`ai`'s deploy workflow reads `REGION`, `PROJECT_ID`, `AR_REPO`, `SERVICE_AI` and `JOB_DATASETS_REFERENCE_GATE` as variables and `WIF_PROVIDER` and `WIF_SA` as secrets from its `dev` GitHub Environment. Each is an output of this stack, `foundation` or `apis` (`datasets_reference_gate_job_name`, so the `apis` stack is applied first), and `deploy_values` in `scripts/deploy-targets.sh` maps each name to its output. In dfo-prod the `production` environment also gets `JOB_LANGFUSE_EXPORT`, from the `langfuse_export_job_name` output, which dfo-dev's state lacks because the Job does not exist there, and `JOBS_HARNESS_MAINTENANCE`, from the `harness_maintenance_job_list` output ("Harness maintenance jobs").

Run **`just handoff ai`** (`scripts/handoff.sh dfo-dev ai`) after applying the `foundation` and `ai` stacks, and again after either renames a resource it hands over. It reads those outputs and sets them on `ai`'s `dev` GitHub Environment with `gh`, using your GitHub login. Nothing else sets them.

The script uses `gh` because a Terraform `integrations/github` resource would need a long-lived GitHub admin credential stored in Secret Manager, which defeats the keyless WIF design. `ai`'s `deploy/README.md` describes how its workflow uses each value.
