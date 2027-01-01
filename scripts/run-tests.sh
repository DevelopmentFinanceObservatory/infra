#!/usr/bin/env bash
# Runs every scripts/*.test.sh in parallel, then `node --test` over
# .github/scripts/*.test.js. `just test` and the `script-tests` job in
# .github/workflows/checks.yml both run this file.
#
# Needs bash, jq, node and npm (the capture test runs `npm ci` against the
# registry). Tests that need a real terraform skip those cases when it is not on
# PATH.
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

# Ten minutes at most where `timeout` exists, so a hung test fails by name with
# its log before the job's timeout ends the run with nothing printed.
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
