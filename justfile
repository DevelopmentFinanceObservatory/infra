# Terraform has one root per environment x stack (see README.md). Recipes
# default to the dcp stack; override from the command line:
#   just ENV=dfo-dev STACK=ai apply
#   just ENV=dfo-prod STACK=dcp plan

ENV           := "dfo-dev"
STACK         := "dcp"
PROJECT       := if ENV == "dfo-dev" { "dev-fin-observatory" } else if ENV == "dfo-prod" { "prod-fin-observatory" } else { error("unknown ENV '" + ENV + "' (expected dfo-dev or dfo-prod)") }
DC_KEY_SECRET := "dc-api-key"
STUDIO_TOKEN_SECRET := ENV + "-studio-api-token"

# The module version in infra/stacks/dcp/main.tf's source ref. An unpinned uvx
# call would float to the latest datacommons-cli on PyPI.
DCP_CLI_VERSION := "1.1.7"

# datacommons-cli finds its project and resources by running `terraform output
# -json` in its working directory. --project-id with --instance-name assumes the
# state prefix terraform/state/<instance>, which misses this repo's
# terraform/state/<env>/dcp. So every recipe that calls the CLI starts with `cd
# {{TF_DIR}} &&`.
TF_DIR  := "infra" / ENV / STACK

GCP_ADC := env_var("HOME") / ".config/gcloud/application_default_credentials.json"

_default:
    @just --list --unsorted

# Authenticate gcloud + application-default credentials
auth:
    gcloud auth login
    gcloud auth application-default login

# A new stack's state prefix has no state object yet, and creating one is a
# write the read-only CI planner can't make. So run this by hand, once, before a
# new stack's first PR can pass `plan`.
[doc("terraform init a stack for the first time, by hand")]
bootstrap: _check-gcloud
    cd {{TF_DIR}} && terraform init

#   just grant-dc-key alice@example.org
[doc("Grant a collaborator read access to the DC API key secret")]
grant-dc-key email: _check-gcloud
    gcloud secrets add-iam-policy-binding {{DC_KEY_SECRET}} --member='user:{{email}}' --role='roles/secretmanager.secretAccessor' --project={{PROJECT}}

# For an account in a group listed in the studio_token_readers object of the ai
# stack's principals secret. Only the token goes to stdout, so `export
# STUDIO_API_TOKEN=$(just studio-token)` works. Needs only `gcloud auth login`,
# not application-default credentials.
[doc("Print the studio API token (for members of the studio_token_readers group)")]
studio-token:
    #!/usr/bin/env bash
    set -euo pipefail
    account=$(gcloud auth list --filter=status:ACTIVE --format='value(account)')
    if [ -z "$account" ]; then
        echo "Error: no active gcloud account. Run 'gcloud auth login' with your granted account." >&2
        exit 1
    fi
    echo "Reading {{STUDIO_TOKEN_SECRET}} in {{PROJECT}} as $account" >&2
    gcloud secrets versions access latest --secret={{STUDIO_TOKEN_SECRET}} --project={{PROJECT}} \
        || { echo "Hint: check $account belongs to the group listed in studio_token_readers ('gcloud config set account <email>'), and that 'gcloud config get billing/quota_project' is unset." >&2; exit 1; }

# Install dev tooling (uv sync + pre-commit hooks)
install:
    uv sync
    uv run pre-commit install

# terraform init for the selected stack: just STACK=foundation init
init: _check-gcloud
    cd {{TF_DIR}} && terraform init

# terraform plan for the selected stack
plan: _check-gcloud
    cd {{TF_DIR}} && terraform plan

# terraform apply for the selected stack
apply: _check-gcloud
    cd {{TF_DIR}} && terraform apply

# Break-glass deploy with your own gcloud credentials. The routine path is
# dfo-dcp's CI opening a PR against image.auto.tfvars. Use this recipe only when
# that path is unavailable: it skips the PR, the plan-comment trail, and the
# destroy guard. Pass a digest, as CI pins:
#   just deploy northamerica-northeast1-docker.pkg.dev/.../dfo-services-image@sha256:<digest>
[doc("Pin a dcp services image by digest, bypassing the automated PR")]
deploy image: _check-gcloud
    #!/usr/bin/env bash
    set -euo pipefail
    TFVARS="infra/{{ENV}}/dcp/image.auto.tfvars"
    ( cd "infra/{{ENV}}/dcp" && terraform apply -var="datacommons_services_image={{image}}" )
    sed -i.bak -E "s|^[[:space:]]*datacommons_services_image[[:space:]]*=.*|datacommons_services_image = \"{{image}}\"|" "$TFVARS"
    # sed exits 0 even if it matched nothing, so a reshaped assignment line
    # would leave the committed pin wrong with the apply already live.
    if ! grep -qF "datacommons_services_image = \"{{image}}\"" "$TFVARS"; then
        echo "Error: $TFVARS still doesn't contain the expected pin line after sed." >&2
        echo "The apply above already ran against live state — fix $TFVARS by hand" >&2
        echo "and commit it, or the committed pin will disagree with what's deployed." >&2
        rm -f "$TFVARS.bak"
        exit 1
    fi
    rm -f "$TFVARS.bak"
    terraform fmt "$TFVARS"
    echo ""
    echo "Deployed. Commit the updated image.auto.tfvars in a PR so CI applies the pin on merge."
    URL=$(cd "infra/{{ENV}}/dcp" && terraform output -raw datacommons_service_url 2>/dev/null || true)
    [ -n "$URL" ] && echo "App: $URL/app"

# Show terraform outputs for the selected stack (add a name for one: just output spanner_database_id)
output *name: _check-gcloud
    cd {{TF_DIR}} && terraform output {{name}}

# terraform fmt across every stack and module
fmt:
    terraform fmt -recursive infra

# Bump DCP_CLI_VERSION above, then run `just dcp-scaffold`. It never touches
# backend.tf or terraform.tfvars: the CLI's backend.tf assumes one stack per
# instance and would point this stack at empty state (see
# infra/dfo-dev/dcp/dfo.README.md). It only stages the files. Read the diff,
# then run `just plan` and check for relocated resources that need `moved`
# blocks.
[doc("Regenerate the dcp stack's CLI-owned Terraform scaffolding")]
dcp-scaffold version=DCP_CLI_VERSION:
    #!/usr/bin/env bash
    set -euo pipefail
    if [ "{{version}}" != "{{DCP_CLI_VERSION}}" ]; then
        echo "Error: asked for {{version}} but DCP_CLI_VERSION is {{DCP_CLI_VERSION}}." >&2
        echo "The CLI version and the module ref must move together — bump" >&2
        echo "DCP_CLI_VERSION in this justfile first, then re-run." >&2
        exit 1
    fi
    DCP_DIR="infra/{{ENV}}/dcp"
    CODE_DIR="infra/stacks/dcp"
    GEN_DIR="$(mktemp -d)"
    trap 'rm -rf "$GEN_DIR"' EXIT
    cd "$GEN_DIR"
    printf 'y\n\n' | uvx --no-cache --from "datacommons-cli=={{version}}" \
        --with "datacommons-admin=={{version}}" datacommons admin init \
        --project-id {{PROJECT}} --instance-name {{ENV}} --force
    cd - >/dev/null
    # `LC_ALL=C` because most locales sort case-insensitively, which would put
    # README.md in the middle and break the match against EXPECTED.
    EXPECTED="README.md backend.tf main.tf outputs.tf terraform.tfvars variables.tf"
    ACTUAL="$(cd "$GEN_DIR/{{ENV}}" && ls -A | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"
    if [ "$ACTUAL" != "$EXPECTED" ]; then
        echo "Error: the CLI emitted an unexpected file set into $GEN_DIR/{{ENV}}/." >&2
        echo "  expected: $EXPECTED" >&2
        echo "  got:      $ACTUAL" >&2
        echo "Update the copy loop below before continuing." >&2
        exit 1
    fi
    for f in main.tf variables.tf outputs.tf; do
        cp "$GEN_DIR/{{ENV}}/$f" "$CODE_DIR/$f"
    done
    cp "$GEN_DIR/{{ENV}}/README.md" "$DCP_DIR/README.md"
    # Edits already in backend.tf or dfo.* files would blend into the diff
    # --stat below and look like part of this change.
    if ! git diff --quiet -- "$DCP_DIR/backend.tf"; then
        echo "Error: backend.tf has uncommitted changes. Commit or revert them" >&2
        echo "with 'git checkout -- $DCP_DIR/backend.tf' before continuing." >&2
        exit 1
    fi
    if ! git diff --quiet -- "$DCP_DIR"/dfo* "$CODE_DIR"/dfo*; then
        echo "Error: a dfo.* file has uncommitted changes. Commit or revert" >&2
        echo "them before continuing." >&2
        exit 1
    fi
    echo ""
    git diff --stat -- "$DCP_DIR" "$CODE_DIR"
    echo ""
    echo "Read the diff above, then run 'terraform init' in $DCP_DIR (the"
    echo "module source ref moved) before 'just plan', and check the plan for"
    echo "relocated resources that need 'moved' blocks."

# terraform validate the selected stack (offline — no credentials needed)
validate:
    cd {{TF_DIR}} && terraform validate

# Run after the foundation and <stack> stacks are applied, and also apis for ai
# and website for dcp, and after `just setup-github-repos --apply` has created the
# environments.
# Needs a GitHub login (gh auth login) in addition to gcloud. `just handoff
# apis` writes to the apis repository's `dev` environment, and `just
# ENV=dfo-prod handoff apis` to its `production`. `just handoff infra` writes
# this repo's planner and applier values into `dev-plan` and `dev` (or `plan`
# and `production`), and needs only foundation applied. `just handoff
# docs-corpus` writes into `corpus-staging` (or `corpus-production`), and needs
# foundation and website applied. With dfo-prod it also reads the staging bucket
# name from dfo-dev's website state.
[doc("Copy deploy config from Terraform outputs into a repo's environments")]
handoff stack="ai": _check-gcloud
    scripts/handoff.sh {{ENV}} {{stack}}

# Dry run unless --apply.
[doc("Converge the repos' rulesets, environments and default branches")]
setup-github-repos *args:
    scripts/setup-github-repos.sh {{args}}

# Needs a GitHub login (gh auth login) and the Apps' key files. Pass only the
# Apps to set.
#   just setup-github-apps --dry-run --pin-key ~/keys/dfo-pin.pem --pin-client-id Iv23li...
[doc("Set the GitHub App credentials in their environments")]
setup-github-apps *args:
    scripts/setup-github-apps.sh {{args}}

# One-time, for a brand-new database: applies the baseline schema, then every
# migration. The CLI talks to Spanner under your ADC and needs
# roles/spanner.databaseAdmin and roles/spanner.databaseUser on your own
# principal, which Terraform does not grant (see README.md). The CLI skips a
# database whose Node table exists. If that check errors, the first statement,
# CREATE TABLE Node, fails against an existing database before any DDL applies.
[doc("Bootstrap schema for a brand-new dcp database")]
init-db: _check-gcloud
    cd {{TF_DIR}} && uvx --from "datacommons-cli=={{DCP_CLI_VERSION}}" --with "datacommons-admin=={{DCP_CLI_VERSION}}" datacommons admin init-db

# Run only after 'terraform apply' has finished: the apply workflow fires
# asynchronously after a merge, and the CLI reads its Spanner targets from
# Terraform outputs. It fails if an ingestion has the lock in Spanner. It needs
# the same two roles as init-db. Migrations are forward-only, and the CLI takes
# no backup. Back up Spanner yourself before proceeding.
[doc("Migrate the dcp database schema forward")]
migrate-db: _check-gcloud
    cd {{TF_DIR}} && uvx --from "datacommons-cli=={{DCP_CLI_VERSION}}" --with "datacommons-admin=={{DCP_CLI_VERSION}}" datacommons admin migrate-db

# Run all pre-commit hooks across the repo
check:
    uv run pre-commit run --all-files

# Keep the versions equal to those of the `workflow-lint` job in
# .github/workflows/checks.yml. Needs docker.
[doc("Lint .github with actionlint and zizmor, as CI does")]
workflow-lint:
    docker run --rm -v "$PWD:/repo" -w /repo rhysd/actionlint:1.7.12@sha256:b1934ee5f1c509618f2508e6eb47ee0d3520686341fec936f3b79331f9315667 -color
    uvx zizmor==1.33.1 --offline .github

# Needs jq, node and npm; no credentials.
[doc("Run the script tests, as CI does")]
test:
    scripts/run-tests.sh

# Lint Python with ruff
lint:
    uv run ruff check .

# Format Python with ruff
format:
    uv run ruff format .

_check-gcloud:
    #!/usr/bin/env bash
    if ! gcloud auth list --filter=status:ACTIVE --format='value(account)' | grep -q .; then
        echo "Error: no active gcloud account. Run 'just auth'."
        exit 1
    fi
    if [ ! -f "{{GCP_ADC}}" ]; then
        echo "Error: GCP Application Default Credentials not found."
        echo "Run 'just auth' (or 'gcloud auth application-default login')."
        exit 1
    fi
