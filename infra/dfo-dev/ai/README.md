# ai — the DFO AI service

One Cloud Run service, `dfo-dev-ai`, running the `ai` repo's image: the agent harness with the MCP servers mounted in-process. It uses the `../../modules/cloud-run-service` module. Values copied from another stack's outputs sit in `env.auto.tfvars` as plain values, so a plan here never depends on that stack having applied.

## Model credentials

The service reads `GOOGLE_API_KEY` from the hand-made secret that `var.gemini_api_key_secret_id` names: `dfo-dev-ai-gemini-api-key` in dev, a key from `dev-fin-observatory`, and `dfo-prod-ai-gemini-api-key` in prod, a key from `gen-lang-client-0530528735`. Gemini rate limits and budgets apply per project, so a key shares its project's quota and budget with the other keys there. Cloud Monitoring's `serviceruntime.googleapis.com/api/request_count`, grouped by `credential_id`, splits requests by key.

`var.gemini_api_key_retained_secret_ids` names secrets a previous revision still mounts, so that it can start instances and take rollback traffic. Dev lists `dfo-dev-gemini-api-key`, the key every dev caller shared before. Empty the list once the rollback window passes.

## data-mcp environment

`DFO_APIS_URL` is the `dfo-dev-apis` Cloud Run URL, a bare host with no path suffix, copied from the `apis` stack's `service_url` output. Unset, it falls back to an address nothing listens on.

`DFO_SITE_ORIGIN` is the website's public origin with no path, copied from the `website` stack's `website_url`. data-mcp builds the artifact links it hands to models from it. The service fails to start without it.

The runtime service account has `roles/run.invoker` on the apis service (`var.apis_service_name`), and the harness sends an ID token as that account on its calls there; see "Caller authentication" in the `apis` stack's README.

`DATA_MCP_URL` and `ANALYSIS_MCP_URL` stay unset, since the harness runs both servers itself.

## presentation-mcp environment

`PRESENTATION_PUBLIC_URL` is the browser-reachable prefix for presentation-mcp: the website's `website_url` plus `/mcp/presentation`. The app views load their theme stylesheet through it. The service fails to start without it.

## analysis-mcp environment

`FRAME_STORE_BUCKET` is the bucket for content-addressed analysis frames. The runtime service account can create and read objects. The bucket has no age rule, because a derived frame's object is the only copy of its op-spec.

## Studio tool transport

`studio_tool_transport` sets `STUDIO_TOOL_TRANSPORT`. Only an image older than dfo-ai#349 reads it: `in_process` makes its Studio call data-mcp and analysis-mcp inside the harness process, and null leaves it on `loopback` HTTP. Later images always run in process and ignore it.

The stack also sets `STUDIO_ENGINE`, which no harness setting reads.

## Ownership split with the `ai` repo

This stack owns the service, and the `ai` repo's CI owns the image ("The image seam" in the module README).

## APIs

The `foundation` and `dcp` stacks enable `run.googleapis.com`, `iam.googleapis.com` and `secretmanager.googleapis.com`. This stack enables only `dns.googleapis.com`.

## Private network path to Postgres

`network.tf` instantiates `../../modules/consumer-psc-network` on `10.100.4.0/24`, this stack's path to the shared Cloud SQL instance. `var.platform_psc_service_attachment_uri` and `var.platform_dns_name` are copied from the `platform` stack's outputs.

## ADK session store

`session_store.tf` gives the harness a database on the shared Cloud SQL instance, `ai-sessions`, and one IAM database user for it, the runtime service account. ADK owns its schema and creates its tables over the same connection the service reads and writes with, so this one identity has USAGE and CREATE on the `public` schema, unlike the `apis` stack's split between a runtime and a migration identity. PUBLIC's default CONNECT is revoked, and the login role leaves out `cloudsql.instances.executeSql`, for the reason `session_store.tf` gives.

The harness connects over IAM, so there is no password.

The revision waits for the database grants (`readiness_dependencies`), which orders Terraform's apply alone. IAM grants take effect some time later, which the harness's startup retry covers.

## Instance cap

`service_max_instances = 2` is a combined ceiling across every revision receiving traffic. An old revision still draining SSE streams keeps its connections through a rollout, so up to four instances can hold connections at once. Each holds at most 5 (`session_store_pool_size` 2, and the card-lineage pool of 3 in `harness/db/engine.py`), so four use at most 20, what the `platform` stack's `max_connections` budget reserves for `ai`. Raise either number only with that budget.

## Studio API token

`studio_token.tf` generates the shared bearer secret the harness's studio routes compare requests against, stores it as `dfo-dev-studio-api-token`, and mounts it as `STUDIO_API_TOKEN`. Without it the harness accepts any non-empty bearer token, on a public URL, and logs `STUDIO AUTH IS OPEN` at startup.

This is the interim scheme. The settled end-state (#12) is a service-to-service ID token from the website proxy, with this service off public access, and this secret then retires. The website mounts it too. Humans who call the studio routes directly get read on it through the principals secret's `studio_token_readers` object, and fetch it with `just studio-token`. To rotate, bump `studio_api_token_version`. The mount pins the version, so the same apply rolls a revision onto the new token. Then roll the website service, which reads `latest` ("Studio proxy and auth env" in `infra/dfo-dev/website/README.md`).

## MCP API token

`mcp_token.tf` generates the shared bearer secret the harness's MCP mounts (`/mcp/data`, `/mcp/analysis`, `/mcp/presentation`) compare requests against, stores it as `dfo-dev-mcp-api-token`, and mounts it as `MCP_API_TOKEN`. Unset, the harness mints a random token for its in-process clients only, and callers outside the process, the e2e test daemon among them, get a `401`.

Humans who call the MCP mounts directly, and whoever configures the e2e test daemon, get read on this secret through the principals secret's `mcp_token_readers` object. To rotate, bump `mcp_api_token_version`. The mount pins the version, so the same apply rolls a revision onto the new token. Then roll the website service, as for the studio token.

## Principals secret

The studio and MCP token readers live in the secret `<namespace>-ai-principals` (`dfo-dev-ai-principals` here, `dfo-prod-ai-principals` in prod). An environment with no readers of a kind has an empty object for it. Both objects have people, each `group:` or `user:` followed by an address:

```json
{
  "studio_token_readers": {"testers": "group:testers@example.org"},
  "mcp_token_readers": {}
}
```

To create the secret, follow "Writing the secret" in [`infra/modules/principals-secret/README.md`](../../modules/principals-secret/README.md), with `dev-fin-observatory` and `dfo-dev-ai-principals`. To change its members, run `scripts/bootstrap-principals.sh edit dev-fin-observatory dfo-dev-ai-principals`. Then dispatch the apply with `--ref dev` and `stack=ai`. That page also has the rules the secret must meet and the relabel order.

## Datasets first-party principal

`DATASETS_FIRST_PARTY_PRINCIPAL` is the shared bearer value the Datasets publish door on `dfo-dev-apis` compares the `x-dfo-principal` header against. The harness sends it on the one call that needs it, publishing an analysis frame. Unset, that call refuses locally with `publish_not_configured`. The `apis` stack creates and rotates the secret, and its README gives the exposure this value narrows but does not close. This stack takes the secret's id as a plain value, because a `data` lookup would fail its plan whenever the `apis` stack had not yet created the secret.

The mount reads `latest`. Rotating the secret in `apis` deletes the old version and rolls only the `apis` service, so a running `ai` instance keeps a value the door no longer accepts. Roll this service after the rotation, with an image-only deploy or an apply here that changes the service. An apply with no other change creates no new revision.

## Live-refresh principal

`LIVE_REFRESH_PRINCIPAL` is the bearer value `POST /api/studio/refresh` compares the `Authorization: Bearer` header against. That endpoint redraws a derived card for a live Studio share without a conversation or a model, and the website calls it. The service and the price key rewrite Job also send it to dfo-apis, as `x-dfo-principal`, to import version 1 datasets. It is separate from `STUDIO_API_TOKEN`. Unset or empty, the endpoint refuses every caller and no version 1 dataset is imported.

The secret is created and rotated in the `apis` stack, as `dfo-dev-live-refresh-principal`. When both stacks change in one merge, `apply.yml` applies `apis` first. The mount reads `latest`, with the same rollout rule as the first-party principal.

## Caller principal

`DFO_CALLER_PRINCIPAL` is the value analysis-mcp sends as `x-dfo-caller-principal` on each analysis runner call, and presentation-mcp on each card an external `/mcp` client creates or revises, beside the `x-dfo-caller` the website names that client by. `dfo-apis` then counts the client's own allowance. Unset, neither header is sent, runner calls carry no client, and every external client's cards spend the one allowance of this service's address.

The secret is created and rotated in the `apis` stack, as `dfo-dev-caller-principal`, with the same mount and rollout rule.

## Langfuse tracing

The harness exports traces to Langfuse Cloud EU when `LANGFUSE_PUBLIC_KEY`, `LANGFUSE_SECRET_KEY` and `LANGFUSE_BASE_URL` are all set. The first two come from the hand-made secrets `dfo-dev-langfuse-public-key` and `dfo-dev-langfuse-secret-key`. `LANGFUSE_BASE_URL` is `https://cloud.langfuse.com`, the region the keys belong to. `LANGFUSE_TRACING_ENVIRONMENT` is `dfo-dev-ai`, so deployed traces filter apart from a local harness's.

Both mounts read `latest`, so after a key rotation roll the service, with an image-only deploy from `ai`'s CI or a `terraform apply` here that changes the service.

After a rollout, `curl <service-url>/status/telemetry` returns `{"telemetry": "langfuse"}` when tracing is on. `off` means one of the three variables is missing or empty, or tracing is disabled, and the startup log says which. Google Frontend answers `/healthz` on Cloud Run, so use `/status/telemetry`.

A rejected key pair leaves the state `langfuse`, and the harness's startup credentials check logs a warning. Traces are accepted once the secret has a valid pair and the service is rolled.

## Jev key

With `DFO_JEV_API_KEY` set, the harness asks Jev for three things: the outline of the card a Studio question is likely to draw, a Studio session's title, and the order of the public MCP's `Next:` lines. When the key is unset or Jev fails, Studio draws no outline and gives no title, and the lines go unranked. The key comes from the hand-made secret `dfo-dev-ai-typesafe-api-key`, separate from the `apis` stack's `dfo-dev-typesafe-api-key` so that the two services' usage and rotation stay apart. The v2 environment's harness mounts this secret too (`jev_secret` in ../../dfo-v2/ai). The mount reads `latest`, so a rotated key reaches the service on its next rollout.

## Langfuse export

`langfuse_export.tf` builds the Cloud Run Job `<namespace>-langfuse-export`, which every hour loads Langfuse observation rows into the BigQuery dataset `langfuse_export` (EU multi-region). Each run replaces one partition per UTC day, from the latest loaded day minus one through today, and an empty table backfills from 2026-10-05. The job creates its `observations` table; Terraform owns the dataset and its grants only. The dfo-ai repo's `deploy/README.md` describes the job's settings and its `--check-day` mode.

Only `infra/dfo-prod/ai/env.auto.tfvars` sets `langfuse_export_enabled`, so dfo-dev has none of it.

The dataset has no `access` blocks, since they would drop the grants that `google_bigquery_dataset_access` resources add here and in the telemetry stack.

The Job is created on the image the service runs and ignores later image changes. dfo-ai's deploy workflow moves it to each new image, when the `JOB_LANGFUSE_EXPORT` variable is set in dfo-ai's GitHub Environment, which `scripts/handoff.sh` writes in dfo-prod alone. Executions have a 30-minute timeout, which also keeps one from overlapping the next trigger, and no retry, since the next hourly run reads the same window again.

## Harness maintenance jobs

`harness_maintenance_jobs.tf` builds four Cloud Run Jobs for dfo-ai's one-off conversation tools, one per module, in every environment. The dfo-ai repo's `deploy/README.md` gives each tool's modes, output and exit codes. An execution with no overrides writes nothing anywhere: each Job's default is its tool's read-only or rolled-back mode, or `--help` for the price key rewrite and the cited-frames export.

| Job                                  | Default command                                                  | Arguments an operator passes                                                                                                                                                        |
| ------------------------------------ | ---------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `<namespace>-ai-plan-rewrite`        | `python -m harness.db.plan_rewrite --count`, read-only           | `-m,harness.db.plan_rewrite` for the dry run; `-m,harness.db.plan_rewrite,--apply`; `-m,harness.db.plan_rewrite,--drop-backup`                                                      |
| `<namespace>-ai-price-key-rewrite`   | `python -m harness.db.price_key_rewrite --help`, usage only      | `-m,harness.db.price_key_rewrite` for the dry run, which rolls back ai's own rows and still imports each version 1 dataset into dfo-apis; `-m,harness.db.price_key_rewrite,--apply` |
| `<namespace>-ai-conversion-restore`  | `python -m harness.db.conversion_restore`, a dry run rolled back | `-m,harness.db.conversion_restore,--apply`                                                                                                                                          |
| `<namespace>-ai-cited-frames-export` | `python -m harness.cited_frames_export --help`, usage only       | `-m,harness.cited_frames_export,--bucket,<project>-ai-materialisation-store`, which writes one new object                                                                           |

An execution's `--args` replace the default arguments whole, so they restate the module: `gcloud run jobs execute JOB --region=REGION --project=PROJECT --wait --args=-m,harness.db.price_key_rewrite,--apply`. `--conversation PK` limits the three database tools. The price key rewrite imports each version 1 dataset into dfo-apis, in a dry run too, so an operator runs even its dry run on purpose. It reads `LIVE_REFRESH_PRINCIPAL`, since dfo-apis imports a version 1 dataset only for its holder. The cited-frames export writes `exports/conversation-frames/v1/<timestamp>.jsonl` to the frame bucket, which dfo-apis' `admin cited-frames-gate --ai-bucket` and `admin backfill-cited-frames` read.

Every Job runs as the service's runtime account, the only login the session database admits, so the tools need no further grant. Executions have a 30-minute timeout, and no Job retries a failed task, since a retry would repeat an `--apply` or `--drop-backup` passed once. The tools report partial outcomes by exit status. `plan_rewrite --drop-backup` exits 3 when its table lock is not granted, meaning busy: read the summary and run the execution again.

The Jobs are created on `var.harness_maintenance_job_image`, or on the image the service reports running when it is null, and ignore later image changes. The price key rewrite, conversion restore and cited-frames export Jobs fail on a missing module until their image is a dfo-ai v2 release. dfo-ai `main` and `dev` have only `harness.db.plan_rewrite`.

dfo-ai's deploy workflow moves the Jobs that the `JOBS_HARNESS_MAINTENANCE` variable of its GitHub Environment names, before it moves the service, when the commit has `harness.db.conversion_restore`. `scripts/handoff.sh` writes that variable in dfo-prod alone. A Job the variable names and the deployer cannot update fails the deploy. Where the variable is unset, point each of those three Jobs at a v2 release image before it first runs, with `gcloud run jobs update JOB --image=IMAGE --region=REGION --project=PROJECT`. The same command runs a release's tools beside a service that still runs the previous image. Terraform never executes or schedules these Jobs.

`var.adopt_hand_made_plan_rewrite_job` imports the `<namespace>-ai-plan-rewrite` Job that was made by hand with `gcloud run jobs deploy`. Both environments' `env.auto.tfvars` set it. The first apply updates the adopted Job in place and changes its default arguments to `-m harness.db.plan_rewrite --count`.

Before the first apply in each environment, compare the plan's diff for `google_cloud_run_v2_job.harness_maintenance["plan-rewrite"]` with `gcloud run jobs describe <namespace>-ai-plan-rewrite --region=REGION --project=PROJECT`, for dev and prod separately. Check every attribute: retries, timeout, env and labels, as well as args, memory and network. The managed Job sets `max_retries = 0`, a 1800 s timeout, 1 vCPU and 1 GiB, the service's PSC network with `PRIVATE_RANGES_ONLY` egress, exactly the three `SESSION_STORE_*` environment variables, and no labels. The apply removes any other environment variable the hand-made Job has, so check that none of them is one an operator relies on.

## Handoff after `apply`

`ai`'s deploy workflow reads `REGION`, `PROJECT_ID`, `AR_REPO`, `SERVICE_AI` and `JOB_DATASETS_REFERENCE_GATE` as variables and `WIF_PROVIDER` and `WIF_SA` as secrets from its `dev` GitHub Environment. Each is an output of this stack, `foundation` or `apis`, so the `apis` stack is applied first. In dfo-prod the `production` environment also gets `JOB_LANGFUSE_EXPORT` and `JOBS_HARNESS_MAINTENANCE`. `deploy_values` in `scripts/deploy-targets.sh` maps each name to its output.

Run **`just handoff ai`** (`scripts/handoff.sh dfo-dev ai`) after applying the `foundation` and `ai` stacks, and again after either renames a resource it hands over. It sets those values with `gh`, using your GitHub login. Nothing else sets them.

It is a script because a Terraform GitHub resource would need a long-lived GitHub admin credential, which defeats the keyless WIF design. `ai`'s `deploy/README.md` describes how its workflow uses each value.
