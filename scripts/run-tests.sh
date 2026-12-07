#!/usr/bin/env bash
# Runs the repository's script tests: every scripts/*.test.sh, in parallel,
# then `node --test` over .github/scripts/*.test.js. `just test` and the
# `script-tests` job in .github/workflows/checks.yml both run this file, so a
# local run and CI cover the same tests.
#
# Each shell test's output is held back and printed once it finishes, so
# parallel runs do not interleave. In GitHub Actions each log sits in a
# `::group::`, and a failing test is marked with `::error::`. The script prints
# how many tests ran and how many failed, and exits 1 on any failure or when it
# finds no tests. Each shell test gets ten minutes where `timeout` exists (it
# does on ubuntu-latest), so a hung test fails by name with its log instead of
# running into the job's timeout with nothing printed.
#
# Needs bash, jq, node and npm (the capture test runs `npm ci` against the
# registry). The tests stub gh, gcloud, curl and terraform. With a real
# terraform on PATH, bootstrap-principals.test.sh also runs its parity cases.
#   scripts/run-tests.sh
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

logs="$(mktemp -d)"
trap 'rm -rf "$logs"' EXIT

shopt -s nullglob
shell_tests=(scripts/*.test.sh)
js_tests=(.github/scripts/*.test.js)
shopt -u nullglob

if [ "${#shell_tests[@]}" -eq 0 ] || [ "${#js_tests[@]}" -eq 0 ]; then
    echo "Error: found ${#shell_tests[@]} shell tests and ${#js_tests[@]} JS tests; expected both" >&2
    exit 1
fi

jobs="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2)"

# One shell test: log to $logs/<name>.log and its exit status to <name>.status.
run_one() {
    local test="$1" name
    name="$(basename "$test")"
    local status=0
    if command -v timeout >/dev/null; then
        timeout 600 bash "$test" >"$logs/$name.log" 2>&1 || status=$?
    else
        bash "$test" >"$logs/$name.log" 2>&1 || status=$?
    fi
    echo "$status" >"$logs/$name.status"
}
export -f run_one
export logs

# shellcheck disable=SC2016 # $1 expands in the child shell
printf '%s\0' "${shell_tests[@]}" | xargs -0 -n 1 -P "$jobs" bash -c 'run_one "$1"' _

failed=0
ran=0
for test in "${shell_tests[@]}"; do
    name="$(basename "$test")"
    status="$(cat "$logs/$name.status" 2>/dev/null || echo missing)"
    ran=$((ran + 1))
    [ "${GITHUB_ACTIONS:-}" = true ] && echo "::group::$test (exit $status)" || echo "=== $test (exit $status)"
    cat "$logs/$name.log"
    [ "${GITHUB_ACTIONS:-}" = true ] && echo "::endgroup::"
    if [ "$status" != 0 ]; then
        failed=$((failed + 1))
        [ "${GITHUB_ACTIONS:-}" = true ] && echo "::error file=$test::$test failed (exit $status)"
    fi
done

for test in "${js_tests[@]}"; do
    ran=$((ran + 1))
    [ "${GITHUB_ACTIONS:-}" = true ] && echo "::group::$test" || echo "=== $test"
    status=0
    node --test "$test" || status=$?
    [ "${GITHUB_ACTIONS:-}" = true ] && echo "::endgroup::"
    if [ "$status" != 0 ]; then
        failed=$((failed + 1))
        [ "${GITHUB_ACTIONS:-}" = true ] && echo "::error file=$test::$test failed (exit $status)"
    fi
done

echo "Ran $ran test files (${#shell_tests[@]} shell, ${#js_tests[@]} JS); $failed failed."
[ "$failed" -eq 0 ]
