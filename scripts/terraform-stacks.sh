#!/usr/bin/env bash
# Maps branches to environments and changed paths to stacks, for
# .github/workflows/plan.yml and apply.yml. Run it from the repository root.
#
# Usage:
#   terraform-stacks.sh environment <branch>
#     Prints the directory under infra/ that a branch plans and applies. For a
#     plan, <branch> is the pull request's base branch.
#   terraform-stacks.sh changed <environment> [--allow-removed] < changed-paths
#     Prints a JSON array of the stacks that the paths change. A change to a
#     module selects every stack that calls it, directly or through another
#     module.
#
# A path under a stack root that no longer exists exits 1, since the stack's
# resources would stay in state with nothing to plan or apply them. Destroy them
# before removing the root. --allow-removed reports the root and maps the rest.
set -euo pipefail

fail() {
    echo "terraform-stacks.sh: $*" >&2
    exit 1
}

annotate() {
    if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
        echo "::$1::$2" >&2
    else
        echo "terraform-stacks.sh: $1: $2" >&2
    fi
}

environment_for_branch() {
    case "$1" in
        dev) echo dfo-dev ;;
        main) echo dfo-prod ;;
        *) fail "no Terraform environment for branch '$1'" ;;
    esac
}

# Matches sources such as "../../modules/cloud-run-service" from a stack root
# and "../cloud-run-service" from inside infra/modules. A deleted module stays
# in the list, so a change that deletes it selects the stacks that still call
# it.
module_calls() {
    local dir="$1"
    set -- "$dir"/*.tf
    [ -e "$1" ] || return 0
    grep -ohE 'source[[:space:]]*=[[:space:]]*"(\.\./)+(modules/)?[A-Za-z0-9_-]+"' "$@" |
        sed -E 's#.*/([A-Za-z0-9_-]+)"$#\1#' |
        sort -u
}

stack_modules() {
    local seen="" queue next name
    queue="$(module_calls "$1")"
    while [ -n "$queue" ]; do
        next=""
        for name in $queue; do
            case " $seen " in *" $name "*) continue ;; esac
            seen="$seen $name"
            next="$next $(module_calls "infra/modules/$name" | tr '\n' ' ')"
        done
        queue="$(echo "$next" | xargs)"
    done
    # shellcheck disable=SC2086 # word-splitting the space-separated list is intended
    printf '%s\n' $seen
}

removed_stacks() {
    local root="$1" path name
    while IFS= read -r path; do
        case "$path" in "$root"/*/*)
            name="${path#"$root"/}"
            name="${name%%/*}"
            [ -d "$root/$name" ] || echo "$name"
            ;;
        esac
    done | sort -u
}

changed_stacks() {
    local root="infra/$1" allow_removed="$2" paths removed name dir stack prefixes module path prefix
    [ -d "$root" ] || fail "environment directory $root does not exist"
    paths="$(cat)"
    removed="$(removed_stacks "$root" <<<"$paths")"
    for name in $removed; do
        if [ "$allow_removed" = "--allow-removed" ]; then
            annotate warning "This change removes the stack root $root/$name. Nothing plans or applies it now, so its resources must already be destroyed."
        else
            annotate error "This change removes the stack root $root/$name, which would leave its resources in state with nothing to manage them. Destroy them first, then add the allow-destroy label to remove the root."
        fi
    done
    if [ -n "$removed" ] && [ "$allow_removed" != "--allow-removed" ]; then
        exit 1
    fi
    for dir in "$root"/*/; do
        [ -d "$dir" ] || continue
        stack="$(basename "$dir")"
        prefixes="infra/stacks/$stack/ $root/$stack/"
        for module in $(stack_modules "$root/$stack"); do
            prefixes="$prefixes infra/modules/$module/"
        done
        while IFS= read -r path; do
            for prefix in $prefixes; do
                case "$path" in "$prefix"*)
                    echo "$stack"
                    continue 3
                    ;;
                esac
            done
        done <<<"$paths"
    done | jq -Rsc 'split("\n") | map(select(. != ""))'
}

[ $# -ge 2 ] || fail "usage: terraform-stacks.sh environment <branch> | changed <environment> [--allow-removed]"
case "$1" in
    environment) environment_for_branch "$2" ;;
    changed)
        case "${3:-}" in "" | --allow-removed) ;; *) fail "unknown option '$3'" ;; esac
        changed_stacks "$2" "${3:-}"
        ;;
    *) fail "unknown command '$1'" ;;
esac
