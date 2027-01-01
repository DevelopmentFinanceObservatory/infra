# Maintainer notes

This page covers what a ONE Data maintainer needs to run this repository: access, Terraform state, CI, releases, wiring a service repository, and operating the dcp stack. Contributors who only edit Terraform need [CONTRIBUTING.md](../CONTRIBUTING.md).

## Prerequisites

- [just](https://github.com/casey/just), the task runner (`brew install just`).
- [uv](https://docs.astral.sh/uv/), which runs `uvx datacommons-cli`.
- [Terraform](https://developer.hashicorp.com/terraform/install) 1.11 or later.
- The [gcloud CLI](https://cloud.google.com/sdk/docs/install) with Application Default Credentials (`gcloud auth application-default login`).
- A Data Commons API key from [apikeys.datacommons.org](https://apikeys.datacommons.org).

Local plan and apply of the `dcp` stack read the Data Commons API key from the `dc-api-key` secret. An admin grants read access with `just grant-dc-key <email>`, after which you run `just bootstrap`.

### Cloud agent sessions

`scripts/dfo-gcp COMMAND` gives a command Google Cloud dev, Gemini and TypeSafe access in a cloud agent session, where an HTTPS proxy adds the saved keys to requests and the session holds none. For example, `dfo-gcp just dev` in the `apis` repository runs the search engine against dev data. It serves Application Default Credentials for `dfo-dev-claude-reader`, a service account created by hand outside Terraform with the same access as `dfo-dev-apis-eval-reader`: it reads the origin catalogue and graph release buckets and invokes the dev apis and Data Commons services. On your own machine, use `just auth` instead.

## Environments

| Environment | GCP project            | Namespace  | Region                    |
| ----------- | ---------------------- | ---------- | ------------------------- |
| `dfo-dev`   | `dev-fin-observatory`  | `dfo-dev`  | `northamerica-northeast1` |
| `dfo-prod`  | `prod-fin-observatory` | `dfo-prod` | `europe-west1`            |

Recipes default to the `dcp` stack in `dfo-dev`. `ENV=dfo-prod` selects prod, and the project follows `ENV`.

## State

Dev state lives in `gs://tf-state-dfo-dev-dev-fin-observatory`, with one prefix per stack at `terraform/state/dfo-dev/<stack>`. Prod state lives in `gs://tf-state-dfo-prod-prod-fin-observatory` under `terraform/state/dfo-prod/<stack>`.

## CI

CI applies changes. `dev` is the integration branch and deploys dfo-dev. `main` deploys dfo-prod.

### Pull requests into dev

A pull request into `dev` runs `.github/workflows/plan.yml`, which checks formatting across `infra/` and posts a `terraform plan` for each changed stack under `infra/dfo-dev` as its own pull request comment. Plans run as the read-only `dfo-infra-planner` service account over Workload Identity Federation, in the `dev-plan` GitHub environment.

`dev` requires no approval and four checks:

- `terraform fmt check` covers formatting.
- `Changed stacks planned` fails unless every changed stack planned and cleared the destroy guard.
- `Prod pin placeholder unchanged` fails a pull request that adds, edits, renames or deletes `infra/dfo-prod/dcp/image.auto.tfvars`, unless its head sets the file to `main`'s current version, as a sync of `main` into `dev` does.
- `Checks passed` is the result of `.github/workflows/checks.yml`, described below.

The per-stack `plan (<stack>)` jobs are not required, since a matrix job exists only for a changed stack. A pull request that deletes or renames a stack root fails `Detect changed stacks` until it carries the `allow-destroy` label, so destroy the stack's resources first. A draft pull request runs no jobs in `plan.yml`, `plan-prod.yml` or `prod-pin-placeholder.yml`. Marking it ready starts them.

Every `terraform init` in the workflows passes `-lockfile=readonly`, so a job fails when a root's `.terraform.lock.hcl` and its provider constraints disagree. To change a provider, run `terraform init -upgrade` in the root and commit the lock file with hashes for both platforms: `terraform providers lock -platform=linux_amd64 -platform=darwin_arm64`.

Merging to `dev` runs `.github/workflows/apply.yml`, which applies the stacks changed since the branch's previous commit to dfo-dev as the privileged `dfo-infra-applier`, in the `dev` GitHub environment. Nothing gates the apply inside the workflow. The review and the required checks are the gate.

### Checks on every pull request

`.github/workflows/checks.yml` runs on every pull request, whatever its base branch, with no paths filter, so a required check always starts. Drafts skip it, and marking the pull request ready starts it. It holds no secrets and reaches no cloud.

- `Workflow lint` runs actionlint and zizmor over `.github/`.
- `Script tests` runs `scripts/run-tests.sh`: every `scripts/*.test.sh`, and `node --test` over `.github/scripts/*.test.js`. The tests need bash, jq, node and npm, and stub `gh`, `gcloud` and `curl`. `capture-website-page-history.test.sh` runs `npm ci`, which reaches the npm registry. The checks that plan with mocked providers, such as `terraform-tests.test.sh`, are skipped without `terraform` on the path. CI installs it.
- `Checks passed` fails unless both jobs succeeded. It is the one required check of this workflow, on `dev` and on `main`.

`just test` and `just workflow-lint` run the same commands locally.

### Dependency updates

`.github/dependabot.yml` opens weekly pull requests against `dev` for GitHub Actions, the Terraform roots under `infra/dfo-dev` and `infra/dfo-prod`, uv, and the npm lock file in `scripts/website-page-history`. Each ecosystem waits seven days after a release (`cooldown`) and folds minor and patch updates into one pull request and major updates into another. Security updates open against `main`. Terraform major updates are ignored, since the provider constraints are `>=` and one pull request could move a major version across every lock file. The dcp module ref in `infra/stacks/dcp/main.tf` is also ignored, because it moves with `DCP_CLI_VERSION` through `just dcp-scaffold`.

Dependabot's Terraform support may not refresh a root's lock file from a constraint in a local module. If a provider update does not arrive, change the constraint and run `terraform init -upgrade` as described above.

`pyproject.toml` sets `exclude-newer = "7 days"` for uv, so `uv lock` and `uv sync` skip any package released in the last week. To take a security fix younger than a week, add an exception such as `exclude-newer-package = { filelock = false }` under `[tool.uv]` next to the setting, run `uv lock --upgrade-package <name>`, and remove the exception once the release is a week old.

### Pull requests into main

A pull request into `main` runs `.github/workflows/plan-prod-dispatch.yml`, which holds no secrets and dispatches `.github/workflows/plan-prod.yml` on `main` with the pull request's number and head commit. Each plan job waits in the `plan` environment for a `release` team member to approve it, then plans the merge commit as `Prod plan (<stack>)`, with every script taken from a checkout of `main`. The result is the required commit status `Prod changed stacks planned` on the head.

- A run dispatched on `main` carries `refs/heads/main` in its token and loads the workflow and its scripts from `main`, so the repository needs no Actions policy admitting `pull_request_target`, which GitHub blocks on public repositories by default.
- The pull request must be open, not a draft, and from a branch in this repository. A fork's pull request cannot dispatch, so it never gets the required check.
- A run refuses to plan or to report success once the pull request or `main` has moved since it started. The `main` ruleset's required checks are strict, so a release pull request merges only while its head holds `main`'s current commit, and bringing it up to date dispatches a fresh plan.
- The prod planner's WIF binding requires the `plan` environment, and the prod applier's requires `production`, so the planner token never matches the applier.

`main` requires one approval, `terraform fmt check`, `Checks passed` and `Prod changed stacks planned`. A release pull request's head is a branch cut from `dev`, so updating it from `main` is a push to a branch the `dev` ruleset does not cover. Merging to `main` runs `apply.yml` against dfo-prod, and each apply job waits in the `production` environment for the `release` team.

### Destroy guard

Both plan workflows pass the saved plan to `scripts/check-destroys.sh`. It fails the job if the plan would delete or replace a Spanner instance or database, a Cloud SQL instance or database, a GCS bucket, a BigQuery dataset or reservation, a Secret Manager secret, or a VPC network, subnetwork, reserved address, DNS zone or DNS record set. A replace counts as a delete. Add the `allow-destroy` label to the pull request to override, on the plan and on the merge that follows. `apply.yml` runs the guard again and applies the saved plan that it cleared.

`google_storage_bucket.datasets_working` and `datasets_pinned` in `infra/stacks/dcp/dfo_datasets.tf` also carry `prevent_destroy`, which stops Terraform generating a destructive plan for them at all. That holds on the break-glass path below, where `check-destroys.sh` does not run.

### Settings a running image reads

The service repositories deploy the images, so a plan can remove a v2 setting that the running image still reads, and turn that part of version 2 off. `scripts/check-live-settings.sh` runs on every plan and before every apply, and fails when a plan removes a v2 setting that the source of the running image names. No label overrides it. Deploy the release that stops reading the setting, then run the plan again. An owner applying by hand runs it on the saved plan first.

[switch-to-v2.md](switch-to-v2.md) is the plan for moving dev and production to version 2.

### Principal addresses

Stacks read group and person addresses from Secret Manager secrets named `<namespace>-<stack>-principals`. Before Terraform runs, `scripts/mask-principals.sh` registers the current addresses with the Actions log masker, and the PR comments and job summaries strip the same list.

`scripts/tf-capture.sh` also redacts every `user:` and `group:` address, because Terraform prints the member in IAM resource IDs during refresh and destruction, including members that have been removed from the secret.

The mask step fails if it cannot list the project's secrets or read a principals secret. The applier reads through `roles/secretmanager.admin`. Grant the planner `roles/secretmanager.secretAccessor` when creating the secret.

`just test` covers the capture, the masking and the comment output.

### Re-applying and break-glass

`apply.yml` takes a `workflow_dispatch` with a `stack` input, for re-applying one stack from the head of the branch it is dispatched on (`dev` for dfo-dev, `main` for dfo-prod) without a commit that touches it.

If CI is unavailable, an owner with local apply credentials may apply directly with `just auth`, then `just STACK=<stack> apply`. Use this only as a fallback. It bypasses the pull request review, the plan-comment trail, and the destroy guard, leaving `prevent_destroy` as the only backstop.

## Wiring a service repository

A service repository's deploy workflows read GitHub App credentials and deploy variables from GitHub, and fail at the first step that reads a missing one.

1. Run `just setup-github-repos --apply` once to create each repository's rulesets, `dev` and `production` environments, and default branch. It prints its writes and makes none without `--apply`.
2. Run `just setup-github-apps` to set the App credentials in those environments. `just setup-github-apps --dry-run` prints the writes `scripts/setup-github-apps.sh` would make.
3. After `foundation` and the service's own stack have applied, run `just ENV=<env> handoff <stack>` for ai, apis, dcp, or website. ai also needs `apis` applied, and dcp needs `website` applied.

This repository's own plan and apply workflows read `WIF_PROVIDER` and the planner or applier service account from their GitHub environments, and the repository holds none at repository level. After `foundation` applies, `just ENV=<env> handoff infra` sets them from foundation's outputs: the planner's in `dev-plan` (dfo-dev) or `plan` (dfo-prod), and the applier's in `dev` or `production`.

## Releasing to prod

Prod runs from `main` in each of the ten DevelopmentFinanceObservatory repositories. A release is a pull request from `dev` into `main`. Merging it deploys prod through the repository's `production` GitHub environment, which admits only `main` and requires the `release` team to approve the deployment.

Each repository's `main` ruleset requires one approval from someone with write access. `scripts/setup-github-repos.sh` writes these rulesets, the `dev` rulesets, the environments, and the `release` team's write access on the ten repositories. The `dcp` repository's `dev` ruleset allows merge commits only, because upstream syncs keep history shared with datacommonsorg/website through the merge's second parent, which a squash or rebase drops. Outside this repository no CI check is required on `main`, because prod pull request CI skips by design and a skipped required check passes.

Two GitHub Apps hold pin credentials. `dfo-release` opens dcp's prod pin pull requests from dcp's `production` environment, and `dfo-pin` opens its dev pin pull requests from dcp's `dev` environment, both against this repository. Run `just setup-github-apps` to set their credentials. `scripts/setup-github-apps.sh` refuses an environment that `scripts/setup-github-repos.sh` has not created.

## The dcp stack

### Deploy

```bash
cd infra/dfo-dev/dcp
terraform init && terraform apply
```

After `apply` completes, grant the operator `roles/spanner.databaseAdmin` and `roles/spanner.databaseUser` on the dcp database for `init-db` and `migrate-db`.

Ingestions run from the pipelines repository's `*_dc_ingestion` Dagster assets. An operator running them needs `roles/storage.objectUser` on the bucket named by the `storage_artifacts_bucket_name` output, because the assets upload the import bundle with the operator's own credentials. The operator also needs `roles/iam.serviceAccountTokenCreator` on the ingestion workflow service account (printed in the Terraform outputs), because the assets start the workflow as that service account:

```bash
gcloud iam service-accounts add-iam-policy-binding \
  <ingestion-workflow-sa>@<project>.iam.gserviceaccount.com \
  --member="user:<email>" \
  --role="roles/iam.serviceAccountTokenCreator"
```

Then initialise the database:

```bash
just init-db
```

### Shipping a new services image

dcp's Cloud Run service lives inside the pinned upstream stack module, which leaves nothing here for `lifecycle.ignore_changes` to target the way `ai` and `apis` do. Changing the image is an ordinary Terraform change, so it goes through the plan and apply flow.

A routine deploy is a merge to the `dcp` repository's `dev` branch. Its CI builds and pushes the image, then opens (or force-pushes) a pull request here on the fixed branch `deploy/dcp-dev` that changes only `infra/dfo-dev/dcp/image.auto.tfvars`. The `dev` ruleset requires no approval, so the pull request auto-merges once its required checks pass, and `apply.yml` applies the pin. A GitHub App installation token scoped to dcp's `dev` GitHub environment opens it, and the WIF binding on `dfo-dcp-deployer` covers only the Artifact Registry push.

Two things this depends on live outside this repository's Terraform: auto-merge enabled on the `infra` GitHub repository, and dcp's `dev` GitHub environment existing with its deployment branch policy restricted to `dev`. `scripts/setup-github-repos.sh --apply` sets both.

For a break-glass deploy, `just deploy <image>` applies an image, given by digest, directly against live state with your own `gcloud` credentials, then pins it in `infra/dfo-dev/dcp/image.auto.tfvars`. Commit the pin it writes, or the next `apply` takes the image back. Use it only when the automated path is unavailable. It bypasses the pull request review, the plan-comment trail, and the destroy guard. `image.auto.tfvars` is unowned in `.github/CODEOWNERS`, so committing it directly needs no code-owner review either.

### Upgrading the DCP module

```bash
just dcp-scaffold 1.1.7
```

Set `DCP_CLI_VERSION` in the `justfile` to the new version first, because the recipe refuses any other. It regenerates `main.tf`, `variables.tf`, `outputs.tf`, and `README.md` from the upstream CLI. It copies the three `.tf` files over the tracked files in `infra/stacks/dcp`, which every environment's dcp root links to, and `README.md` into `infra/<ENV>/dcp`. It leaves `backend.tf` and `terraform.tfvars` untouched, because the CLI's own `backend.tf` assumes one stack per instance and would point this stack at empty state. [infra/dfo-dev/dcp/dfo.README.md](../infra/dfo-dev/dcp/dfo.README.md) explains why. It fails on uncommitted edits to `backend.tf` or any `dfo.*` file, and when the set of files the CLI emits differs from the six it expects.

The recipe only writes files. Read the diff, then run `terraform init` in that directory before `just plan`, because the module source ref moves on every version bump. Use plain `init`: `-upgrade` would also re-resolve every provider and rewrite the committed `.terraform.lock.hcl`, which pins provider versions on purpose. `terraform init -backend=false` runs the same install with no GCP credentials, enough to review an upgrade. Then check the plan for relocated resources that need `moved` blocks before committing.
