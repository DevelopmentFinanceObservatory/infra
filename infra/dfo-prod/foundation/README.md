# foundation (prod)

Prod's copy of the foundation stack. The `.tf` files are symlinks to `infra/stacks/foundation`; `infra/dfo-dev/foundation/README.md` describes what they build. This directory holds prod's backend, tfvars, and lock file.

## Apply order

Foundation applies first, before every other prod stack, since it creates the identities CI runs as. The first apply is manual, by a project owner with their own `gcloud` credentials. Apply it again once `dcp` has applied, to fill in the ingestion operator grants.

The planner binds to the infra repo's `plan` environment and the applier to its `production` environment, both on `main`. Run `just setup-github-repos --apply` before the first CI plan or apply, since it creates both environments with a branch policy that admits only `main` and the `release` team as reviewers. Then run `just ENV=dfo-prod handoff infra`, which reads `workload_identity_provider`, `planner_service_account`, and `applier_service_account` from this stack and sets `WIF_PROVIDER` and `WIF_PLAN_SA` in the `plan` environment, and `WIF_PROVIDER` and `WIF_APPLY_SA` in `production`, on `DevelopmentFinanceObservatory/infra`. The repo holds no WIF values of its own, so the plan and apply workflows fail at the auth step until they exist.

## Made by hand first

- The `prod-fin-observatory` project, linked to a billing account, with `serviceusage.googleapis.com` enabled.

- The state bucket `tf-state-dfo-prod-prod-fin-observatory`. The bucket grants `projectViewer` `roles/storage.legacyObjectReader`, left from the default object ACL it was created with, and the planner holds `roles/viewer`, so that grant lets it read every object in the bucket and its `objectViewer` grant on this repository's state prefixes restricts nothing. Remove the grant with

  ```sh
  gcloud storage buckets remove-iam-policy-binding gs://tf-state-dfo-prod-prod-fin-observatory \
    --member=projectViewer:prod-fin-observatory --role=roles/storage.legacyObjectReader --condition=None
  ```

  `--condition=None` names the unconditioned grant. The bucket also holds the planner's conditional `objectViewer` grant, so gcloud refuses the command without it.

  Dev's bucket has no such grant.

- The `dfo-prod-foundation-principals` secret in `prod-fin-observatory`, which `scripts/bootstrap-principals.sh` writes. "Writing the secret" in `infra/modules/principals-secret/README.md` gives the steps, and `infra/dfo-dev/foundation/README.md` "Principals secret" gives the keys. Create it with `scripts/bootstrap-principals.sh prod-fin-observatory dfo-prod-foundation-principals FILE`, and change its members with `scripts/bootstrap-principals.sh edit prod-fin-observatory dfo-prod-foundation-principals`. The planner account does not exist before the first apply, so create writes the secret and its first version, then exits 1 naming the missing account. The first apply creates the account and its access to the secret (`principals_planner`), so that exit needs no further step. After the first manual apply, dispatch the apply with `--ref main` and `stack=foundation` for a change. Prod's `ingestion_operators` object holds the ingestion group, and its `applier_impersonators` object is empty until the project owners who may impersonate the applier are added. Its `budget_alerts` object is empty until the budget has recipients beyond the billing admins. Plan fails while the secret does not exist.

- The `dc-api-key` secret, holding the Data Commons API key. The planner's access grant on it fails while the secret does not exist.

- The `dfo-prod-apis-principals`, `dfo-prod-ai-principals`, `dfo-prod-telemetry-principals` and `dfo-prod-pipelines-principals` secrets, which `scripts/bootstrap-principals.sh` writes (see `infra/dfo-prod/apis/README.md`, `infra/dfo-prod/ai/README.md`, `infra/dfo-prod/telemetry/README.md` and `infra/dfo-prod/pipelines/README.md`). `principals_secret_stacks` in `env.auto.tfvars` lists `foundation`, `apis`, `ai`, `telemetry` and `pipelines`, and the planner's access grant on each secret fails while that secret does not exist.

## After the first apply

`env.auto.tfvars` sets `billing_export_dataset_id`, so this stack creates the `billing_export` dataset. A billing account admin then turns the export on in the console, as `infra/dfo-dev/foundation/README.md` "Billing export" describes.

## Placeholders in the tfvars

- `budget.auto.tfvars` leaves the Gemini budgets off until the key projects are known. See "Gemini spend budgets".

## Gemini spend budgets

Prod gives each Gemini caller its own key: the apis service, the search catalogue Job, the ai service and the dcp prototype app. All four keys sit in one AI Studio project, `gen-lang-client-0530528735`, so one budget covers them and Monitoring's request counts by credential split spend by caller. Their secrets are `dfo-prod-apis-gemini-api-key`, `dfo-prod-search-catalogue-gemini-api-key`, `dfo-prod-ai-gemini-api-key` and `dfo-prod-dcp-gemini-api-key`, each made by hand with a version before the stack that reads it plans. To switch the budgets on, fill in `budget.auto.tfvars`:

- `billing_account_id`, the DFO billing account, which `gcloud billing projects describe <project_number>` prints.
- `gemini_key_projects`, one entry for `gen-lang-client-0530528735`, keyed by a name such as `prod-services`, with that project's `project_number` and, optionally, its own `budget_usd`.

Recipients beyond the billing admins go in the principals secret's `budget_alerts` object. The applier then needs Billing Account Costs Manager and the planner Billing Account Viewer on that billing account, as `infra/dfo-dev/foundation/README.md` "Gemini spend budget" describes, with the `prod-fin-observatory` service accounts in the commands.
