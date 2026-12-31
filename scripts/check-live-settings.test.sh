#!/usr/bin/env bash
# Scenario tests for check-live-settings.sh against stub `terraform` and
# `gcloud`, and against local repositories in place of GitHub, so nothing
# reaches the network. checks.yml runs it on every pull request through
# scripts/run-tests.sh. To run it by hand:
#   scripts/check-live-settings.test.sh
set -euo pipefail

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/check-live-settings.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/bin"
export STUB_PLAN="$WORK/plan.json" STUB_LOG="$WORK/calls.log" STUB_TAG=""
unset "${!GIT_@}"
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.$WORK/repos/.insteadOf"
export GIT_CONFIG_VALUE_0="https://github.com/DevelopmentFinanceObservatory/"

cat >"$WORK/bin/terraform" <<'STUB'
#!/usr/bin/env bash
[ "$1 $2" = "show -json" ] || { echo "stub: unexpected terraform $*" >&2; exit 2; }
cat "$STUB_PLAN"
STUB
# The registry gives $STUB_TAG to the digest the tests ask for and another tag
# to another digest. An empty $STUB_TAG is a refused call.
cat >"$WORK/bin/gcloud" <<'STUB'
#!/usr/bin/env bash
echo "gcloud $*" >>"$STUB_LOG"
[ -n "$STUB_TAG" ] || { echo "ERROR: PERMISSION_DENIED" >&2; exit 1; }
image=projects/p/locations/l/repositories/r/packages/i
printf '%s\t%s\n' "$image/tags/$(printf 'c%.0s' {1..40})" "$image/versions/sha256:$(printf 'b%.0s' {1..64})" \
    "$image/tags/$STUB_TAG" "$image/versions/sha256:$(printf 'a%.0s' {1..64})"
STUB
chmod +x "$WORK/bin/terraform" "$WORK/bin/gcloud"
export PATH="$WORK/bin:$PATH"

# commit <repo> <path> <text>: commits one file and prints the commit.
commit() {
    local dir="$WORK/repos/$1"
    [ -d "$dir" ] || git init -q "$dir"
    mkdir -p "$dir/$(dirname "$2")"
    echo "$3" >"$dir/$2"
    git -C "$dir" add -A
    git -C "$dir" -c user.name=t -c user.email=t@example.invalid commit -qm "$2"
    git -C "$dir" rev-parse HEAD
}
api_reads="$(commit apis src/app.py 'v2_mount_service: bool = False')"
api_reads_source="$(commit apis src/config.py 'principal_source: str')"
api_reads_rest="$(commit apis src/limits.py 'takedown_components: bool
cache_layers: Literal["all"]
admission: Literal["modules"]')"
commit apis tests/test_app.py 'DFO_V2_MOUNT_SERVICE' >/dev/null
api_done="$(git -C "$WORK/repos/apis" rm -q src/app.py src/config.py src/limits.py && commit apis src/latest.py 'admission: Admission')"
api_tooling="$(commit apis deploy/release_check.py 'V2_MOUNT_SERVICE = 1')"
site_reads="$(commit website src/lib/latest.ts 'process.env.V2_SEARCH_ENABLED')"

env_of() { printf '%s\n' "$@" | jq -R '{name: ., value: "true"}' | jq -s .; }
# plan <type> <image> <before names> <after names>
plan() {
    # shellcheck disable=SC2086 # the names are words
    jq -n --arg type "$1" --arg image "$2" --argjson before "$(env_of $3)" --argjson after "$(env_of $4)" '
      def body($env): [{containers: [{image: $image, env: $env}]}]
        | if $type == "google_cloud_run_v2_job" then [{template: .}] else . end;
      {resource_changes: [{address: "x.this", type: $type,
        change: {before: {template: body($before)}, after: {template: body($after)}}}]}' >"$STUB_PLAN"
}
run() {
    : >"$STUB_LOG"
    set +e
    out="$(cd "$WORK" && "$SCRIPT" tfplan 2>&1)"
    status=$?
    set -e
}
failures=0
# expect <what> <status> [text the output holds]
expect() {
    if [ "$status" = "$2" ] && [[ "$out" == *"${3:-}"* ]]; then
        echo "ok: $1"
    else
        echo "FAIL: $1 (status $status, expected $2)"
        printf '%s\n' "$out" | sed 's/^/    /'
        failures=$((failures + 1))
    fi
}
service=google_cloud_run_v2_service
job=google_cloud_run_v2_job
registry=example.invalid/p/r

plan $service "$registry/dfo-apis:$api_reads" "DFO_V2_MOUNT_SERVICE TIER" "TIER"
run
expect "an image that reads the removed mount is refused" 3 "x.this loses DFO_V2_MOUNT_SERVICE"

plan $job "$registry/dfo-apis:$api_reads" "DFO_V2_MOUNT_SERVICE" "TIER"
run
expect "a Job is read one template deeper" 3 "loses DFO_V2_MOUNT_SERVICE"

plan $service "$registry/dfo-apis:$api_reads_source" "DATASETS_PRINCIPAL_SOURCE" "TIER"
run
expect "the principal source counts" 3 "DATASETS_PRINCIPAL_SOURCE"

for setting in DFO_TAKEDOWN_COMPONENTS DFO_SEARCH_CACHE_LAYERS DFO_ADMISSION; do
    plan $service "$registry/dfo-apis:$api_reads_rest" "$setting" "TIER"
    run
    expect "$setting counts" 3 "loses $setting"
    plan $service "$registry/dfo-apis:$api_done" "$setting" "TIER"
    run
    expect "$setting passes once no settings class has it" 0 "does not read"
done

plan $service "$registry/dfo-apis:$api_tooling" "DFO_V2_MOUNT_SERVICE" "TIER"
run
expect "release tooling runs outside the image" 0 "does not read"
[ -z "$(find "$WORK" -maxdepth 1 -name '*live*')" ] || { echo "FAIL: the plan's JSON was left behind"; failures=$((failures + 1)); }

plan $service "$registry/dfo-apis:$api_done" "DFO_V2_MOUNT_SERVICE DATASETS_PRINCIPAL_SOURCE" "TIER"
run
expect "an image that names them in tests alone passes" 0 "does not read"

plan $service "$registry/dfo-apis:unknown" "DFO_V2_MOUNT_SERVICE TIER" "DFO_V2_MOUNT_SERVICE"
run
expect "a plan that removes no v2 setting needs no source" 0 "removes no v2 setting"

plan $service "$registry/dfo-apis:unknown" "DFO_V2_MOUNT_SERVICE" "TIER"
run
expect "a tag that is no commit is an error" 1 "cannot be read"

plan $service "$registry/dfo-apis:$(printf '0%.0s' {1..40})" "DFO_V2_MOUNT_SERVICE" "TIER"
run
expect "a commit GitHub lacks is an error" 1 "cannot be read"

plan $service "gcr.io/cloudrun/hello" "V2_SEARCH_ENABLED" "TIER"
run
expect "another image is an error" 1 "cannot be read"

digest="sha256:$(printf 'a%.0s' {1..64})"
plan $service "$registry/dfo-website@$digest" "V2_SEARCH_ENABLED" "TIER"
STUB_TAG="$site_reads" run
expect "a digest is read through its registry tag" 3 "V2_SEARCH_ENABLED"
grep -qF "list $registry/dfo-website " "$STUB_LOG" || { echo "FAIL: the registry was asked: $(cat "$STUB_LOG")"; failures=$((failures + 1)); }
plan $service "$registry/dfo-website@sha256:$(printf 'd%.0s' {1..64})" "V2_SEARCH_ENABLED" "TIER"
STUB_TAG="$site_reads" run
expect "a digest without a tag is an error" 1 "cannot be read"
run
expect "a digest the registry does not answer for is an error" 1 "cannot be read"

echo '{}' >"$STUB_PLAN"
run
expect "an empty plan passes" 0

if [ "$failures" -ne 0 ]; then
    echo "$failures check(s) failed" >&2
    exit 1
fi
echo "all checks passed"
