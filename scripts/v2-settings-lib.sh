# shellcheck shell=bash
# Reads each environment's settings at the revision an edit starts from. The
# sourcing script sets ROOT.
#
# dfo-dev applies from `dev` and dfo-prod from `main`, so the order of an
# environment's edits is their order on that branch. A pull request into another
# branch has edits that were already applied one by one, as a release or a sync
# into `v2` does, so there is no order to check. The one exception is `dev`,
# where each dfo-prod edit is written before its release.
#
# checks.yml sets V2_SETTINGS_BASE to the commit a pull request merges into and
# V2_SETTINGS_BRANCH to the branch. By hand, the base is where the branch left
# the environment's own branch.

# Prints `applied` where the edits already ran in order on another branch.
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

# Prints nothing where the file is absent.
file_at() {
    [ -z "$(git -C "$ROOT" ls-tree --name-only "$1" -- "$2")" ] || git -C "$ROOT" show "$1:$2"
}
