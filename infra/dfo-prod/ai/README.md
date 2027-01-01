# ai (prod)

Prod's copy of the ai stack. The `.tf` files are symlinks to `infra/stacks/ai`; `infra/dfo-dev/ai/README.md` describes what they build. This directory has prod's backend, tfvars and lock file.

## Apply order

Ai applies after `foundation`, `platform`, `dcp`, and `apis`, and before `website`, which reads this stack's token secrets. The service mounts the `apis` stack's `dfo-prod-datasets-first-party-principal`, `dfo-prod-live-refresh-principal`, and `dfo-prod-caller-principal` secrets, and grants its runtime account `roles/run.invoker` on `dfo-prod-apis`, so both must exist.

## Made by hand first

Four secrets, each with at least one version:

- `dfo-prod-ai-gemini-api-key`, the service's Gemini API key, from `gen-lang-client-0530528735`, the AI Studio project that has every prod Gemini key. The keys share that project's rate limits. Plan fails until the secret exists.
- `dfo-prod-langfuse-public-key` and `dfo-prod-langfuse-secret-key`, a Langfuse Cloud EU key pair.
- `dfo-prod-ai-principals`, the studio and MCP token readers. Create it with `scripts/bootstrap-principals.sh prod-fin-observatory dfo-prod-ai-principals FILE`, as "Writing the secret" in `infra/modules/principals-secret/README.md` describes, and change its members with `scripts/bootstrap-principals.sh edit prod-fin-observatory dfo-prod-ai-principals`. Then dispatch the apply with `--ref main` and `stack=ai`. Both objects are empty until someone needs a token. Plan fails while the secret does not exist.

## Langfuse export

Prod builds the `dfo-prod-langfuse-export` Job, its hourly trigger and the `langfuse_export` dataset (`infra/dfo-dev/ai/README.md`, "Langfuse export"). `scripts/handoff.sh dfo-prod ai` writes the Job name to dfo-ai's `production` GitHub Environment as `JOB_LANGFUSE_EXPORT`. Run it after the apply that creates the Job. Until the variable is set, dfo-ai's deploy leaves the Job on its bootstrap image, and an image older than the export module fails every hourly run.

## Studio tool transport

`env.auto.tfvars` sets `studio_tool_transport = "in_process"`. From dfo-ai#349 on, the harness always runs in process and ignores the setting, so it matters only while an older image serves (`infra/dfo-dev/ai/README.md`, "Studio tool transport").

## Harness maintenance jobs

`harness_maintenance_jobs.tf` builds the `dfo-prod-ai-plan-rewrite`, `dfo-prod-ai-price-key-rewrite`, `dfo-prod-ai-conversion-restore` and `dfo-prod-ai-cited-frames-export` Jobs (`infra/dfo-dev/ai/README.md`, "Harness maintenance jobs"). `env.auto.tfvars` sets `adopt_hand_made_plan_rewrite_job = true`, so the first apply imports the hand-made `dfo-prod-ai-plan-rewrite` Job and moves its default arguments to `--count`. The other three Jobs fail on a missing module until their image is a dfo-ai v2 release. Before the first apply, compare the plan's diff for `google_cloud_run_v2_job.harness_maintenance["plan-rewrite"]` with `gcloud run jobs describe dfo-prod-ai-plan-rewrite --region=europe-west1 --project=prod-fin-observatory`. Cover retries, timeout, env and labels as well as args, memory and network, as `infra/dfo-dev/ai/README.md` describes. Record production's result separately from dev's.

`scripts/handoff.sh dfo-prod ai` writes the four Job names to dfo-ai's `production` GitHub Environment as `JOBS_HARNESS_MAINTENANCE`, from this stack's `harness_maintenance_job_list` output. Run it after the apply that creates the Jobs and the deployer's `roles/run.developer` on them, and before the deploy of the first dfo-ai v2 release, which then moves the Jobs to its image. If the variable is set before that apply, the deploy of a v2 release fails on the first Job it cannot update. Until the variable is set, a deploy leaves the Jobs on their image, and `gcloud run jobs update` moves each one by hand.
