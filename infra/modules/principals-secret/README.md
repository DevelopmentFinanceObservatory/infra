# principals-secret

Reads a stack's hand-made Secret Manager secret `<namespace>-<stack>-principals`, which has the addresses the stack grants or notifies, and checks it at plan. This keeps every address out of this public repository and its plan logs. The `foundation`, `apis`, `ai`, `telemetry` and `pipelines` stacks call it with their stack name. Plan fails while the secret, or the planner's access to it, does not exist.

`schemas.json` has each stack's keys and the patterns. `scripts/bootstrap-principals.sh` and `scripts/mask-principals.sh` read the same file. The patterns use only ASCII classes and the `\A` and `\z` anchors, which RE2 (Terraform's `regex`) and Oniguruma (jq's `test`) read the same way.

## Rules

- The secret is one JSON object with every required key of the stack's schema, each an object of labels and values. A key that the schema marks `optional` may be left out. A key that the schema does not list is refused.
- The secret is the compact, key-sorted JSON the script writes. A version written any other way fails plan, which catches a repeated key that `jsondecode` settles silently.
- A label has only lower-case letters, digits, hyphens and underscores. Labels appear in resource addresses and public plan comments, so name one by role, such as `dev-1` or `devs`. An address is refused.
- A `person` value is `group:` or `user:` followed by an address. Every object that grants IAM takes `person` values. A service account, a workload identity principal (`principal://` or `principalSet://`) or a domain gets a named Terraform resource in the stack that owns it, such as `infra/dfo-dev/apis/eval_reader.tf`. An `email` value is a bare address.
- Grant people through the secret only. A person who also has the same role through a hand-made binding loses it when the entry is removed.
- An address is lower-case ASCII, which keeps the duplicate check and CI's masking exact, since IAM ignores case.
- Each value, and its address without the prefix, has at least 4 characters, the shortest `scripts/mask-principals.sh` can mask. That script reads every principals secret in the project, so a shorter value would block every CI plan there.
- Telemetry's `alerts` needs at least one entry, though the stack does not read it. Every other object may be empty.
- No value appears under two labels of one object, since removing either label would revoke both.

## Writing the secret

Each write adds a version that replaces the whole secret, and the next apply of the stack revokes the grant of any entry the new version leaves out. `scripts/bootstrap-principals.sh` therefore starts every change from the latest version.

Create a secret from a file that has every required key of the stack's schema, each an object (empty where the stack has no entries). Keep the file outside the repository and remove it afterwards:

```sh
scripts/bootstrap-principals.sh <project> <namespace>-<stack>-principals <file>
```

The script validates the file, creates the secret, adds its first version, and then grants `dfo-infra-planner` `roles/secretmanager.secretAccessor` on it. The same command completes a run that failed part way. It refuses a secret that already has other content and points at `edit`. In a fresh environment the planner account does not exist until foundation's first apply, so the script writes the version, names the missing account, and exits 1 with the `grant` command to run after that apply. The foundation stack makes the same grant for each stack in `principals_secret_stacks`, but a stack's first plan can run before that apply.

Grant the planner on its own with `grant`, which is safe to repeat and writes no version. It needs `secretmanager.secrets.getIamPolicy` and `secretmanager.secrets.setIamPolicy` on the secret, as `roles/secretmanager.admin` has:

```sh
scripts/bootstrap-principals.sh grant <project> <namespace>-<stack>-principals
```

Change an existing secret with `edit`:

```sh
scripts/bootstrap-principals.sh edit <project> <namespace>-<stack>-principals
```

The script opens the latest version in `${VISUAL:-${EDITOR:-vi}}`, checks the result against the rules, and adds it as the next version. It needs only the rights to list, read and add versions.

- A graphical editor must wait until the file is closed: set `EDITOR` to a command such as `code --wait`. One that returns at once leaves the copy unchanged, and the script reports "no change".
- A copy that breaks a rule is refused and the editor opens again. Leaving a refused copy unchanged stops with nothing written.
- Any non-zero editor exit stops with nothing written. macOS `/usr/bin/vi` can exit 1 after `:wq` when a command error happened in the session. Run `edit` again, or set `EDITOR` to another editor.
- The script refuses to write when another operator's version has landed since it read.

Writing the secret starts no apply. Dispatch the `Terraform Apply` workflow with `stack` set to the stack's name, on the branch of the environment: `dev` for dfo-dev and `main` for dfo-prod.

```sh
gh workflow run apply.yml --ref <dev or main> -f stack=<stack>
```

The apply moves the stack's grants to the new members. A relabel is the exception: dispatch no apply before its `moved` blocks are merged ([Relabelling](#relabelling)).

## Adding a key

Land an optional key in `schemas.json` before adding it to the secret.

A PR that adds a required key to `schemas.json` fails plan until the secret has it. A branch whose schema lacks the key also fails plan once the secret has it. Land a required key in this order:

1. Open the PR with the new key in `schemas.json` and the resources that read it.
2. From the PR's branch, so that the script validates against the new schema, run `scripts/bootstrap-principals.sh edit <project> <namespace>-<stack>-principals` and add the key with an empty object, such as `"analytics_developers": {}`.
3. Re-run the PR's plan, which should now pass.
4. Merge, so that the PR's own apply is the next apply of the stack.

Every plan and apply of the stack on the environment's branch fails between the second step and the merge, so run the steps back to back. Add members with a later `edit` and apply, once the key is on that branch. Removing a key runs the same order with the key deleted.

One schema serves both environments. Apply the sequence to the dev secret for a PR into `dev`, and to the prod secret when the release PR brings a required key into `main`. For routine edits, check out the environment's branch, so that the script validates against the schema that environment's plans use.

## Relabelling

A relabel with the same value needs a `moved` block for each resource the label keys, for example `moved { from = google_service_account_iam_member.applier_impersonator["old"] to = google_service_account_iam_member.applier_impersonator["new"] }`. Without one, the plan destroys one instance and creates the other on the same binding in no fixed order, and a delete that runs last revokes the member. Labels are not addresses, so the block is safe to commit. The resources each label keys:

- foundation: `applier_impersonator` for an impersonator; the five `ingestion_*` resources for an ingestion operator, where `ingestion_viewer` is keyed `"<label> <role>"`; `budget_email` for a budget alert recipient.
- apis: `apis_invoker` and `apis_viewer` for an invoker; `eval_runs_viewers`, in dfo-dev only, for an eval runs viewer; `datasets_takedown_operator` for a takedown operator.
- ai: `studio_api_token_reader` or `mcp_api_token_readers`.
- pipelines: `runtime_impersonator` for a runtime impersonator.
- telemetry: `reporting_readers`, `people_job_user` and `reporting_readers_mcp_tool_user` for a reader; `people_job_user`, `analytics_developers_writer` and `analytics_developers_source_reader`, keyed `"<label> <dataset>"`, for an analytics developer. A person in both objects has the same label in each and is relabelled in both in one version.

The new version and the `moved` blocks must land with no apply of that stack between them:

1. Open the PR with the `moved` blocks.
2. Write the new version with the script.
3. Re-run the PR's plan, which should show only moves.
4. Merge, so that the PR's own apply is the next apply of the stack.

An apply between steps 2 and 4, or a merge before step 2, replaces each grant in no fixed order, which can revoke the member. If one does, the next apply re-creates the grant. Adding the new label before removing the old one is no way round this, since the duplicate rule refuses it.

## Member-keyed state

The `removed` blocks for `applier_impersonators` and the five `ingestion_operator_*` resources in `infra/stacks/foundation/main.tf`, and for `studio_api_token_readers` in `infra/stacks/ai/studio_token.tf`, make Terraform forget grants that were keyed by member, without destroying the live bindings. The label-keyed resources have the same bindings.
