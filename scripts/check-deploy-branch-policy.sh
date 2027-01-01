#!/usr/bin/env bash
# Audits a service repo's deployment branch policy. It is read-only, and needs
# read access to the repos and no Terraform state.
#
# The WIF binding of each deployer account enforces which ref may deploy
# (infra/modules/github-deployer, repo_env_ref). The environment's branch policy
# is a second check in front of it, set by scripts/setup-github-repos.sh, and
# Terraform cannot assert it. When the two disagree, the next deploy fails at
# the auth step and nothing else reports the mismatch.
#
# With no stack, it checks every deploy target of the environment. dcp matters
# most: its `dev` environment has the dfo-pin App key that opens image-pin PRs
# on infra.
# Usage: scripts/check-deploy-branch-policy.sh <env> [stack]
#   scripts/check-deploy-branch-policy.sh dfo-dev            # every dev target, environment dev
#   scripts/check-deploy-branch-policy.sh dfo-prod apis      # DevelopmentFinanceObservatory/apis, environment production
# Exit:  0 = every checked target has exactly its expected branch policy,
#        1 = at least one target doesn't, or a check couldn't complete.
set -euo pipefail

# Prints the header from "Usage:" on, so the help text has one copy.
print_usage() {
    sed -n '/^# Usage:/,/^set -euo pipefail$/p' "${BASH_SOURCE[0]}" | sed '$d;s/^# \{0,1\}//'
}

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
if [ $# -lt 1 ] || [ $# -gt 2 ]; then
    echo "Expected 1 or 2 arguments: env [stack]." >&2
    print_usage >&2
    exit 1
fi

# shellcheck disable=SC1091 # dynamic path; deploy-targets.sh lives beside this script
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/deploy-targets.sh"

# shellcheck disable=SC1091
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/github-environment.sh"

command -v gh >/dev/null || { echo "gh CLI not found. Install: https://cli.github.com" >&2; exit 1; }
command -v jq >/dev/null || { echo "jq not found." >&2; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "Not logged in to GitHub. Run 'gh auth login'." >&2; exit 1; }

check_target() {
    load_deploy_target "$1" "$2" || return 1
    check_environment "$DEPLOY_REPO" "$DEPLOY_GH_ENV" "$DEPLOY_BRANCH"
}

status=0
dfo_env="$1"

if [ $# -eq 1 ]; then
    if ! stacks="$(deploy_stacks "$dfo_env")"; then
        echo "ERROR: unknown environment '$dfo_env' (expected dfo-dev or dfo-prod)." >&2
        exit 1
    fi
    for stack in $stacks; do
        check_target "$dfo_env" "$stack" || status=1
    done
else
    check_target "$dfo_env" "$2" || status=1
fi

exit "$status"
