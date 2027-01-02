#!/usr/bin/env bash
# Runs every directory under infra/ that has a *.tftest.hcl file, with mocked
# providers and no backend, and every tests/v2.sh, which inspects the mocked
# plan for what the tests' assertions cannot read. A new directory runs without
# being named here. Init downloads providers, so set TF_PLUGIN_CACHE_DIR to
# reuse them.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if ! command -v terraform >/dev/null; then
    echo "skip terraform tests: terraform not on PATH"
    exit 0
fi

# <root>:<test directory> and the -var-file it plans with.
VAR_FILES='dfo-dev/apis:tests/v2on v2-on.tfvars
dfo-prod/apis:tests/v2on v2-on.tfvars'
# Run by tests/readonly.sh in their root, which also inspects their plans.
READONLY='dfo-v2/apis:tests/readonly
dfo-v2/apis:tests/consumers
dfo-v2/apis:tests/drain'

# A data directory of this script's own, so a parallel script initialising the
# same root cannot leave it a half-written .terraform. A module commits no lock
# file, so the one its init writes is removed after the run.
DATA="$(mktemp -d)"
trap 'rm -rf "$DATA"' EXIT
init() {
    TF_DATA_DIR="$DATA/$(basename "$(dirname "$PWD")")-$(basename "$PWD")"
    export TF_DATA_DIR
    if [ -f .terraform.lock.hcl ]; then
        terraform init -backend=false -lockfile=readonly -input=false -no-color >/dev/null
    else
        trap 'rm -f .terraform.lock.hcl' EXIT
        terraform init -backend=false -input=false -no-color >/dev/null
    fi
}

dirs="$(find "$ROOT/infra" -name .terraform -prune -o -name '*.tftest.hcl' -exec dirname {} + | sort -u)"
[ -n "$dirs" ] || { echo "FAIL: no terraform test directory under infra/"; exit 1; }

ran=0
failed=0
readonly_roots=""
while IFS= read -r dir; do
    rel="${dir#"$ROOT"/infra/}"
    root="$(echo "$rel" | cut -d/ -f1-2)"
    tests="${rel#"$root"/}"
    key="$root:$tests"
    if grep -qx "$key" <<<"$READONLY"; then
        grep -qx "$root" <<<"$readonly_roots" || readonly_roots="$readonly_roots$root"$'\n'
        continue
    fi
    args=()
    var_file="$(awk -v k="$key" '$1 == k { print $2 }' <<<"$VAR_FILES")"
    [ -z "$var_file" ] || args=("-var-file=$var_file")
    ran=$((ran + 1))
    (
        cd "$ROOT/infra/$root"
        init
        out="$(terraform test -test-directory="$tests" "${args[@]+"${args[@]}"}" -no-color 2>&1)" || {
            echo "$out"
            echo "FAIL: $key"
            exit 1
        }
        echo "$key ${args[*]+"${args[*]}"}: $(tail -n1 <<<"$out")"
    ) || failed=1
done <<<"$dirs"

while IFS= read -r root; do
    [ -n "$root" ] || continue
    ran=$((ran + 1))
    (
        cd "$ROOT/infra/$root"
        init
        bash tests/readonly.sh >/dev/null && echo "$root: tests/readonly.sh passed (readonly, consumers and drain)"
    ) || { echo "FAIL: $root tests/readonly.sh"; failed=1; }
done <<<"$readonly_roots"

# The roots whose tests/v2.sh must exist, so deleting one fails the run.
V2_ROOTS='dfo-v2/ai
dfo-v2/website'
while IFS= read -r root; do
    [ -f "$ROOT/infra/$root/tests/v2.sh" ] || { echo "FAIL: $root has no tests/v2.sh"; failed=1; }
done <<<"$V2_ROOTS"
v2_roots="$(find "$ROOT/infra" -name .terraform -prune -o -path '*/tests/v2.sh' -print | sort)"
while IFS= read -r script; do
    [ -n "$script" ] || continue
    root="${script#"$ROOT"/infra/}"
    root="${root%/tests/v2.sh}"
    ran=$((ran + 1))
    (
        cd "$ROOT/infra/$root"
        init
        out="$(bash tests/v2.sh 2>&1)" || { tail -n 20 <<<"$out"; exit 1; }
        echo "$root: tests/v2.sh passed"
    ) || { echo "FAIL: $root tests/v2.sh"; failed=1; }
done <<<"$v2_roots"

echo "ran $ran terraform test runs"
[ "$ran" -gt 0 ] || { echo "FAIL: no terraform test ran"; exit 1; }
exit "$failed"
