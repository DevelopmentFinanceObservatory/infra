# foundation (prod)

Prod's copy of the foundation stack. The `.tf` files are symlinks to `infra/stacks/foundation`; `infra/dfo-dev/foundation/README.md` describes what they build. This directory has prod's backend, tfvars and lock file.

## Apply order

Foundation applies first, before every other prod stack, since it creates the identities CI runs as. The first apply is manual, by a project owner with their own `gcloud` credentials. Apply it again once `dcp` has applied, to fill in the ingestion operator grants.

The planner binds to the infra repo's `plan` environment and the applier to its `production` environment, both on `main`. Before the first CI plan or apply:

1. Run `just setup-github-repos --apply`, which creates both environments with a branch policy that admits only `main` and the `release` team as reviewers.
2. Run `just ENV=dfo-prod handoff infra`, which sets `WIF_PROVIDER` and `WIF_PLAN_SA` in `plan`, and `WIF_PROVIDER` and `WIF_APPLY_SA` in `production`. The plan and apply workflows fail at the auth step until they exist.

## Made by hand first

- The `prod-fin-observatory` project, linked to a billing account, with `serviceusage.googleapis.com` enabled.

- The state bucket `tf-state-dfo-prod-prod-fin-observatory`. Its default ACL gives `projectViewer` `roles/storage.legacyObjectReader`, which lets the planner, as a project viewer, read every object in the bucket, past its `objectViewer` grant on this repository's state prefixes. Remove the grant with

  ```sh
  gcloud storage buckets remove-iam-policy-binding gs://tf-state-dfo-prod-prod-fin-observatory \
    --member=projectViewer:prod-fin-observatory --role=roles/storage.legacyObjectReader --condition=None
  ```

  `--condition=None` names the unconditioned grant. gcloud refuses the command without it, since the bucket also has the planner's conditional grant.

- The `dfo-prod-foundation-principals` secret. "Writing the secret" in `infra/modules/principals-secret/README.md` gives the steps, and `infra/dfo-dev/foundation/README.md` "Principals secret" gives the keys. Create it with `scripts/bootstrap-principals.sh prod-fin-observatory dfo-prod-foundation-principals FILE`, and change its members with `scripts/bootstrap-principals.sh edit prod-fin-observatory dfo-prod-foundation-principals`, then dispatch the apply with `--ref main` and `stack=foundation`. The planner account does not exist before the first apply, so create exits 1 naming it. That exit needs no further step, since the first apply creates the account and its access (`principals_planner`). Plan fails while the secret does not exist.

- The `dc-api-key` secret, with the Data Commons API key. The planner's access grant on it fails while the secret does not exist.

- The `dfo-prod-apis-principals`, `dfo-prod-ai-principals`, `dfo-prod-telemetry-principals` and `dfo-prod-pipelines-principals` secrets, as each stack's README describes. The planner's access grant on each secret in `principals_secret_stacks` fails while that secret does not exist.

## After the first apply

This stack creates the `billing_export` dataset. A billing account admin then turns the export on in the console, as `infra/dfo-dev/foundation/README.md` "Billing export" describes.

## Placeholders in the tfvars

- `budget.auto.tfvars` leaves the Gemini budgets off. See "Gemini spend budgets".

## Gemini spend budgets

Each prod Gemini caller has its own key: the apis service (`dfo-prod-apis-gemini-api-key`), the search catalogue Job (`dfo-prod-search-catalogue-gemini-api-key`), the ai service (`dfo-prod-ai-gemini-api-key`) and the dcp prototype app (`dfo-prod-dcp-gemini-api-key`). Each secret is made by hand with a version before the stack that reads it plans. All four keys come from one AI Studio project, `gen-lang-client-0530528735`, so one budget covers them, and Monitoring's request counts by credential split spend by caller. To switch the budgets on, fill in `budget.auto.tfvars`:

- `billing_account_id`, the DFO billing account, which `gcloud billing projects describe <project_number>` prints.
- `gemini_key_projects`, one entry for `gen-lang-client-0530528735`, keyed by a name such as `prod-services`, with that project's `project_number` and, optionally, its own `budget_usd`.

Recipients beyond the billing admins go in the principals secret's `budget_alerts` object. The applier then needs Billing Account Costs Manager and the planner Billing Account Viewer on that billing account, as `infra/dfo-dev/foundation/README.md` "Gemini spend budget" describes, with the `prod-fin-observatory` service accounts in the commands.
