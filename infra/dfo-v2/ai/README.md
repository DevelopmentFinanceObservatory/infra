# Isolated ai harness

This root runs the shared ai stack in `v2-fin-observatory` as one service, `dfo-v2-ai`, with 2 vCPUs and 2 GiB, zero to two instances and request-based CPU. Its ADK session store is the `ai-sessions` database on `dfo-v2-platform-postgres`. It mounts no Langfuse key (`langfuse_tracing_enabled = false`) and has no export Job. It mounts dev's Jev key, `dfo-dev-ai-typesafe-api-key` in `dev-fin-observatory` (`jev_secret`), so v2 shares dev's TypeSafe usage and rotation. The apply grants v2's runtime service account `roles/secretmanager.secretAccessor` on that secret, so it needs permission to set IAM on it. It creates the stack's four harness maintenance Jobs. Applying it incurs charges, so obtain approval first.

## Order

Apply ../foundation, ../platform, ../apis and ../deploy-identity first. The service and the maintenance Jobs send their egress onto the API root's `dfo-v2-apis-psc` subnet and use that root's endpoint and private zone for the database, so this root leaves out the stack's network.tf and builds no network. In its place, network.tf declares `module "psc_network"` from `shared-psc-network/`, which reads that network and subnet by name and gives the two outputs the stack's main.tf and harness_maintenance_jobs.tf read. The plan fails if ../apis has not built them. It reads the API root's principal secrets by id. The operator who plans and applies needs permission to impersonate `dfo-infra-applier@v2-fin-observatory.iam.gserviceaccount.com` (`roles/iam.serviceAccountTokenCreator` on it), since sql_provider.tf runs the database provisioning scripts as that account.

The service's images live in this root's own `dfo-ai` Docker repository (access.tf), and the ai deployer holds `roles/artifactregistry.writer` on that repository alone. It has no grant on `datacommons`, which holds the API's images. The repository's cleanup policies (access.tf) delete a tagged image once it is more than 30 days old, unless it is among the 10 most recent versions, which `keep-recent` keeps whatever their age. Untagged images match neither policy and stay. Every deploy pushes an image tagged with its commit, so an image older than 30 days survives only while fewer than ten newer deploys have run.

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

These paths answer anyone without a token:

- the files under `/mcp/presentation`: the theme stylesheets, the chart renderer and its fonts, which a chart view's iframe loads from the MCP host's browser with no bearer;
- `/docs`, `/docs/oauth2-redirect`, `/redoc` and `/openapi.json`, FastAPI's defaults, which give the route schema;
- `/mcp/healthz`, the child servers' health;
- `/status/telemetry` and `/healthz`, which give the service name, version and telemetry backend. `/healthz` reaches the app only on a path Cloud Run's front end does not answer itself.

None of them runs a model or reads data, and the dev and production services answer the same paths. `presentation_public_url` points at this service's own `/mcp/presentation`, since the private website would refuse the iframe's requests.

Testers read the two tokens through the reader objects of `dfo-v2-ai-principals`. The runtime account `dfo-v2-ai-run@v2-fin-observatory.iam.gserviceaccount.com` invokes the API through the stack's own grant.

## Harness v2 switches

`harness_v2` in env.auto.tfvars follows the mounts of ../apis/consumers.tfvars, which `tests/v2.sh` checks, and sets three variables on the service:

- `V2_GRAPH_ENABLED` reads graph nodes and names through the API's `/internal/graph/` routes, which the graph mount serves.
- `V2_PRESENTATION_ENABLED` reads the Presentation catalogue from `/internal/presentation/catalogue` at startup. The service fails to start while the API does not answer it.
- `V2_COMPONENTS_ENABLED` stores charts as v2 components, which needs the components mount and component writes.

Under the API's account authority these calls need this service's runtime account in `isolated_service_accounts.ai`, which that overlay sets. Apply ../apis with the overlay and ../website before this root. While `harness_v2` is empty the service renders none of the three and the harness uses the v1 routes. [docs/switch-to-v2.md](../../../docs/switch-to-v2.md) says when dev and production set it.

## Harness maintenance Jobs

harness_maintenance_jobs.tf creates `dfo-v2-ai-plan-rewrite`, `dfo-v2-ai-price-key-rewrite`, `dfo-v2-ai-conversion-restore` and `dfo-v2-ai-cited-frames-export`. The stack's own table in ../../dfo-dev/ai/README.md gives each Job's default command and the arguments an operator passes. Each default writes nothing: `--count`, `--help`, or a dry run that rolls back. Each Job sets `max_retries = 0`, and nothing executes or schedules it. They run as the service's runtime account on the API root's subnet.

v2 holds no hand-made plan rewrite Job, so env.auto.tfvars sets `adopt_hand_made_plan_rewrite_job = false` and the import block adopts nothing.

The Jobs are created on the image the service reports, because `harness_maintenance_job_image` stays null. A Cloud Run Job needs an image that exists when it is created, which is why the service module bootstraps on `gcr.io/cloudrun/hello`. The `dfo-ai` repository is empty until the first deploy, and that deploy needs the repository and the service this root creates. So the order is:

1. Apply this root. The service and the four Jobs start on `gcr.io/cloudrun/hello`, and the `dfo-ai` repository is created empty. An execution in this state fails before any tool runs, since that image does not carry the harness, and writes nothing.
2. Run the ai repository's `v2` deploy. It pushes `northamerica-northeast1-docker.pkg.dev/v2-fin-observatory/dfo-ai/dfo-ai:<sha>` and moves the service to it. It moves the Jobs only where `JOBS_HARNESS_MAINTENANCE` names them ("Environment handoff").
3. Before each execution, point the Job at the image to run: `gcloud run jobs update dfo-v2-ai-<tool> --image=northamerica-northeast1-docker.pkg.dev/v2-fin-observatory/dfo-ai/dfo-ai:<sha> --region=northamerica-northeast1 --project=v2-fin-observatory`. Terraform ignores the Job image after creation, so this update shows no drift. The step is required: a Job keeps the image it was last pointed at, and once the cleanup policies delete that image, an execution on it fails. Point it at the image the service runs, or another one still in the repository.

A Job created after the first deploy, for example after a destroy, starts on the dfo-ai image the service then runs.

## Environment handoff

`scripts/handoff.sh` covers dev and production only, so set these by hand in the `v2` environment of `DevelopmentFinanceObservatory/ai`, then check them with `gh variable list --repo DevelopmentFinanceObservatory/ai --env v2`. The names are the ones dfo-ai's `deploy/README.md` lists on its `v2` branch.

The `v2` deploy runs only once the repository variable `DEPLOY_V2` (a repository variable, outside the environment) is `true`. Set it after the environment holds the values below; until then a push to `v2` skips the deploy.

| GitHub name                   | Kind   | Value                                                        | Source                                                         |
| ----------------------------- | ------ | ------------------------------------------------------------ | -------------------------------------------------------------- |
| `WIF_PROVIDER`                | secret | the `ai` entry of `consumer_workload_identity_providers`     | ../deploy-identity output                                      |
| `WIF_SA`                      | secret | `dfo-ai-deployer@v2-fin-observatory.iam.gserviceaccount.com` | ../deploy-identity output `consumer_service_accounts.ai`       |
| `REGION`                      | var    | `northamerica-northeast1`                                    | `region` in env.auto.tfvars                                    |
| `PROJECT_ID`                  | var    | `v2-fin-observatory`                                         | `project_id` in env.auto.tfvars                                |
| `AR_REPO`                     | var    | `dfo-ai`                                                     | this root's output `artifact_repository`                       |
| `SERVICE_AI`                  | var    | `dfo-v2-ai`                                                  | this root's output `service_name`                              |
| `JOB_DATASETS_REFERENCE_GATE` | var    | `dfo-v2-datasets-reference-gate`                             | ../apis output `datasets_reference_gate_job_name`              |

The deployer runs the reference gate Job through ../apis's `datasets_reference_gate_ai_deployer` grant, `roles/run.invoker` and `roles/run.viewer` on that one Job, which runs an execution without overrides and lets `--wait` poll it. Leave `JOB_LANGFUSE_EXPORT` unset, since v2 has no export Job and the workflow skips that step without it. Leave `JOBS_HARNESS_MAINTENANCE` unset too, so a deploy leaves the maintenance Jobs on the image an operator last gave them. To have each deploy move them, set it to this root's output `harness_maintenance_job_list`; the deployer holds `roles/run.developer` on each Job.

## Checks

Run these without credentials:

```sh
terraform init -backend=false -lockfile=readonly
terraform validate
terraform test
bash tests/v2.sh
```

The tests mock Google resources. `tests/v2.sh` checks the mocked plan: the root's one grant to `allUsers` or `allAuthenticatedUsers` is `roles/run.invoker` for `allUsers` on `dfo-v2-ai`, the service has no warm instance, uses the API root's network, turns on the three v2 switches, mounts no Langfuse setting, and the root plans no network resource. It checks that the service mounts dev's Jev secret and is granted that one. It also checks the four Jobs by name, that nothing is imported, and that nothing is scheduled. It also checks that no other planned value names a dev or production resource and that the deployer's one registry grant is writer on `dfo-ai`. `terraform test` checks each Job's image, retries, subnet, default arguments and deployer grant. `scripts/terraform-tests.test.sh` runs `tests/v2.sh` in CI after the root's `terraform test`.
