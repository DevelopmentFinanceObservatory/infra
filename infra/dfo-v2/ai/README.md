# Isolated ai harness

This root runs the shared ai stack in `v2-fin-observatory` as one service, `dfo-v2-ai`, with 2 vCPUs and 2 GiB, zero to two instances and request-based CPU. Its ADK session store is the `ai-sessions` database on `dfo-v2-platform-postgres`. It mounts no Langfuse key (`langfuse_tracing_enabled = false`) and has no export Job. Applying it incurs charges, so obtain approval first.

## Order

Apply ../foundation, ../platform, ../apis and ../deploy-identity first. The service sends its egress onto the API root's `dfo-v2-apis-psc` subnet and uses that root's endpoint and private zone for the database, so this root leaves out the stack's network.tf and builds no network. network.tf reads that network and subnet by name, so the plan fails if ../apis has not built them. It reads the API root's principal secrets by id.

The service's images live in this root's own `dfo-ai` Docker repository (access.tf), and the ai deployer holds `roles/artifactregistry.writer` on that repository alone. It has no grant on `datacommons`, which holds the API's images.

## Owner inputs

Create these secrets by hand before the plan:

- `dfo-v2-ai-gemini-api-key`, holding a Gemini API key version for this service alone.
- `dfo-v2-ai-principals`, written with `scripts/bootstrap-principals.sh`. Start with `{"mcp_token_readers":{},"studio_token_readers":{}}`.

Terraform creates `dfo-v2-studio-api-token` and `dfo-v2-mcp-api-token` with generated values.

## Public endpoint

`dfo-v2-ai` is the one public endpoint this root adds, and every other v2 service is private. The stack sets `allow_unauthenticated = true` for dev and production, and this root keeps that setting, which grants `roles/run.invoker` to `allUsers` on this one service and nothing else. The v2 website's Studio and `/mcp` proxies call the harness with its bearer tokens and no Google ID token, so a private service would refuse them. Nothing here is applied before the owner approves.

The harness's own tokens guard everything that reads data or spends model calls:

- `/api/studio/*` takes `STUDIO_API_TOKEN` (`dfo-v2-studio-api-token`).
- `/mcp/*` takes `MCP_API_TOKEN` (`dfo-v2-mcp-api-token`).
- `POST /api/studio/refresh` takes `LIVE_REFRESH_PRINCIPAL`, which ../apis owns.

Three things answer anyone without a token: the presentation theme stylesheets under `/mcp/presentation`, `/status/telemetry`, and `/healthz`. These give the service name, version and telemetry backend. `/healthz` reaches the app only on a path Cloud Run's front end does not answer itself.

Testers read the two tokens through the reader objects of `dfo-v2-ai-principals`. The runtime account `dfo-v2-ai-run@v2-fin-observatory.iam.gserviceaccount.com` invokes the API through the stack's own grant.

## Environment handoff

`scripts/handoff.sh` covers dev and production only, so set these by hand in the `v2` environment of `DevelopmentFinanceObservatory/ai`, then check them with `gh variable list --repo DevelopmentFinanceObservatory/ai --env v2`. The names are the ones dfo-ai's `deploy/README.md` lists on its `v2` branch.

| GitHub name                   | Kind   | Value                                                        | Source                                                         |
| ----------------------------- | ------ | ------------------------------------------------------------ | -------------------------------------------------------------- |
| `WIF_PROVIDER`                | secret | the `ai` entry of `consumer_workload_identity_providers`     | ../deploy-identity output                                      |
| `WIF_SA`                      | secret | `dfo-ai-deployer@v2-fin-observatory.iam.gserviceaccount.com` | ../deploy-identity output `consumer_service_accounts.ai`       |
| `REGION`                      | var    | `northamerica-northeast1`                                    | `region` in env.auto.tfvars                                    |
| `PROJECT_ID`                  | var    | `v2-fin-observatory`                                         | `project_id` in env.auto.tfvars                                |
| `AR_REPO`                     | var    | `dfo-ai`                                                     | this root's output `artifact_repository`                       |
| `SERVICE_AI`                  | var    | `dfo-v2-ai`                                                  | this root's output `service_name`                              |
| `JOB_DATASETS_REFERENCE_GATE` | var    | `dfo-v2-datasets-reference-gate`                             | ../apis output `datasets_reference_gate_job_name`              |

The deployer runs the reference gate Job through ../apis's `datasets_reference_gate_ai_deployer` grant, `roles/run.invoker` and `roles/run.viewer` on that one Job, which runs an execution without overrides and lets `--wait` poll it. Leave `JOB_LANGFUSE_EXPORT` unset, since v2 has no export Job and the workflow skips that step without it.

## Checks

Run these without credentials:

```sh
terraform init -backend=false -lockfile=readonly
terraform validate
terraform test
bash tests/v2.sh
```

The tests mock Google resources. `tests/v2.sh` checks the mocked plan: the root's one grant to `allUsers` or `allAuthenticatedUsers` is `roles/run.invoker` for `allUsers` on `dfo-v2-ai`, the service has no warm instance, uses the API root's network, mounts no Langfuse setting, and the root plans no network resource.
