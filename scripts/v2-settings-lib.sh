# shellcheck shell=bash
# Sourced by apis-settings-parity.test.sh and v2-switch-order.test.sh. Reads
# each environment's settings at the revision an edit starts from.
#
# An environment applies from one branch, dfo-dev from `dev` and dfo-prod from
# `main`, so the order of its edits is their order on that branch. A pull
# request into another branch carries edits that were applied one by one
# already, as a release does dev's into `main` and a sync does both into `v2`,
# so there is no order to check. The one exception is `dev`, where each
# dfo-prod edit is written before its release.
#
# checks.yml sets V2_SETTINGS_BASE to the commit a pull request merges into and
# V2_SETTINGS_BRANCH to the branch. By hand the base is where the branch left
# the environment's own branch. The sourcing script sets ROOT.

# start_of <environment>: the revision an edit starts from, or `applied` where
# the edits already ran in order on another branch. Prints nothing and fails
# when the revision cannot be read.
start_of() {
    local branch=main base
    [ "$1" != dfo-dev ] || branch=dev
    case "$1 ${V2_SETTINGS_BRANCH:-}" in
        "$1 " | "dfo-dev dev" | "dfo-prod main" | "dfo-prod dev") ;;
        *)
            echo applied
            return
            ;;
    esac
    base="${V2_SETTINGS_BASE:-$(git -C "$ROOT" merge-base HEAD "origin/$branch" 2>/dev/null || true)}"
    [ -n "$base" ] && git -C "$ROOT" cat-file -e "$base^{commit}" 2>/dev/null || return 1
    echo "$base"
}

# file_at <revision> <path>: the file there, or nothing where it is absent.
file_at() {
    [ -z "$(git -C "$ROOT" ls-tree --name-only "$1" -- "$2")" ] || git -C "$ROOT" show "$1:$2"
}
