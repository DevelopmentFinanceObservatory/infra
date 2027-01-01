#!/usr/bin/env bash
# Copies dfo-infra's Terraform outputs into a service repo's GitHub Environment
# with `gh`, using your GitHub login. It is the only thing that sets those
# values. deploy_values in scripts/deploy-targets.sh has the table of them.
#
# Terraform does not do this: it would need a long-lived GitHub admin credential
# in Secret Manager, which defeats the keyless WIF design, and the values change
# only when the stacks rename something.
#
# Run it after foundation and every stack the table reads are applied in that
# environment: the stack itself, apis as well for ai, and website for dcp.
# `infra` needs only foundation. `docs-corpus` needs foundation and website, and
# in dfo-prod it also reads dfo-dev's website state, so run `terraform init` in
# infra/dfo-dev/website as well, with that stack applied. Every output is read
# and every environment checked before anything is written, so a missing one
# changes nothing.
#
# The environment must already exist with the branch policy
# scripts/setup-github-repos.sh sets. This script changes no protection. It
# writes nothing at repo level, so an infra job that declares no environment
# cannot authenticate.
#
# Usage: scripts/handoff.sh <env> <stack>
#   scripts/handoff.sh dfo-dev ai        # DevelopmentFinanceObservatory/ai, environment dev
#   scripts/handoff.sh dfo-prod apis     # DevelopmentFinanceObservatory/apis, environment production
#   scripts/handoff.sh dfo-dev infra     # DevelopmentFinanceObservatory/infra, environments dev-plan and dev
#   scripts/handoff.sh dfo-dev docs-corpus   # DevelopmentFinanceObservatory/docs, environment corpus-staging
#   scripts/handoff.sh dfo-prod docs-corpus  # DevelopmentFinanceObservatory/docs, environment corpus-production
set -euo pipefail

# Prints the header from "Usage:" on, so the help text has one copy.
print_usage() {
    sed -n '/^# Usage:/,/^set -euo pipefail$/p' "${BASH_SOURCE[0]}" | sed '$d;s/^# \{0,1\}//'
}

# Before any positional is assigned, so `--help` in any position cannot be taken
# for a stack and write to an environment.
for arg in "$@"; do
    case "$arg" in
    -h | --help)
        print_usage
        exit 0
        ;;
    -*)
        echo "Unrecognized option: $arg" >&2
        print_usage >&2
        exit 1
        ;;
    esac
done
if [ $# -ne 2 ]; then
    echo "Expected 2 arguments: env stack." >&2
    print_usage >&2
    exit 1
fi

dfo_env="$1"
stack="$2"

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091 # dynamic paths; both files live beside this script
source "$repo_root/scripts/deploy-targets.sh"
# shellcheck disable=SC1091
source "$repo_root/scripts/github-environment.sh"

targets="$(handoff_targets "$dfo_env" "$stack")" || exit 1

command -v gh >/dev/null || { echo "gh CLI not found. Install: https://cli.github.com" >&2; exit 1; }
command -v jq >/dev/null || { echo "jq not found." >&2; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "Not logged in to GitHub. Run 'gh auth login'." >&2; exit 1; }

# `output -json NAME` exits 1 with nothing on stdout for a state with no
# outputs, where `output -raw` exits 0 and prints a warning to stdout.
read_output() {
    local dir="$1" name="$2" val
    # stdin is closed so terraform cannot consume the table the caller's loop reads.
    val="$(cd "$dir" && terraform output -json "$name" 2>/dev/null </dev/null |
        jq -r 'select(. != null) | tostring')" || true
    if [ -z "$val" ]; then
        echo "Could not read output '$name' from $dir." >&2
        echo "Has the stack been applied? Try: (cd $dir && terraform init && terraform output $name)" >&2
        exit 1
    fi
    printf '%s' "$val"
}

# Every value is read before any is written. The arrays are parallel, since bash
# 3.2 has no associative arrays. The loops read from variables, not command
# substitutions, so a failed lookup cannot pass as an empty table.
echo ">> Reading dfo-infra outputs..."
repos=() envs=() kinds=() names=() vals=()
checked=""
while read -r repo env branch values_key; do
    [ -z "$repo" ] && continue
    values="$(deploy_values "$values_key" "$dfo_env")" || {
        echo "ERROR: deploy_values lists nothing for $values_key." >&2
        exit 1
    }
    echo "   -> $repo  (environment: $env; terraform env: $dfo_env)"
    while read -r kind name root output; do
        [ -z "$kind" ] && continue
        case "$kind" in
        var | secret) ;;
        *)
            echo "ERROR: unknown kind '$kind' for $name in deploy_values." >&2
            exit 1
            ;;
        esac
        # A plain assignment, so a failed read stops the script under errexit.
        val="$(read_output "$repo_root/$(deploy_tf_dir "$dfo_env" "$root")" "$output")"
        repos+=("$repo")
        envs+=("$env")
        kinds+=("$kind")
        names+=("$name")
        vals+=("$val")
        printf '      %-24s = %s  (%s output %s)\n' "$name" "$val" "$root" "$output"
    done <<<"$values"
    checked="${checked}${repo} ${env} ${branch}"$'\n'
done <<<"$targets"
if [ "${#names[@]}" -eq 0 ]; then
    echo "ERROR: no values resolved for $stack in $dfo_env." >&2
    exit 1
fi

# A value written to a missing environment would create it unrestricted.
echo ">> Checking the target environments..."
ok=true
while read -r repo env branch; do
    [ -z "$repo" ] && continue
    check_environment "$repo" "$env" "$branch" || ok=false
done <<<"$checked"
if [ "$ok" != true ]; then
    echo "ERROR: fix the environments above with scripts/setup-github-repos.sh --apply; nothing was written." >&2
    exit 1
fi

# Variables and secrets follow how the repo's workflows read them (vars.* or
# secrets.*). The secrets' values are non-sensitive identifiers.
i=0
while [ "$i" -lt "${#names[@]}" ]; do
    echo ">> Setting ${names[$i]} ${kinds[$i]} in '${envs[$i]}' on ${repos[$i]}..."
    case "${kinds[$i]}" in
    var) gh variable set "${names[$i]}" --env "${envs[$i]}" --repo "${repos[$i]}" --body "${vals[$i]}" ;;
    secret) gh secret set "${names[$i]}" --env "${envs[$i]}" --repo "${repos[$i]}" --body "${vals[$i]}" ;;
    esac
    i=$((i + 1))
done

echo ""
echo "Done. Wrote ${#names[@]} values for $stack in $dfo_env:"
while read -r repo env branch; do
    [ -z "$repo" ] && continue
    echo "   $repo '$env': gh variable list --env $env --repo $repo && gh secret list --env $env --repo $repo"
done <<<"$checked"
