#!/usr/bin/env bash
# Three checks on the settings every apis container shares.
#
# Token audience, with no terraform needed: each environment's apis tfvars set
# datasets_service_token_audience, and every value is the URL its ai and website
# roots call the API at, which is the audience those services mint their token
# for.
#
# Website origin, with no terraform needed: in each environment one apis tfvars
# file sets dfo_cors_origins, and every file that does lists that environment's
# website origin.
#
# Container parity, with terraform: every Cloud Run container in the apis
# stack that runs the application image carries every entry of the plan's
# v2_container_env output, the /v2 settings and the first-party accounts: each
# key present, each value equal. No container may set a DFO_V2_* variable the
# output does not name. It plans each apis root with mocked providers
# (tests/settings in dfo-dev, dfo-prod and dfo-v2) and reads every
# google_cloud_run_v2_service and google_cloud_run_v2_job from the plan, so a
# new Job is covered without being named here. The dfo-v2 root also plans
# readonly.tfvars with consumers.tfvars, the overlay it runs with
# (tests/consumers).
#
# The search query parser service runs another repository's image and is the
# one container left out (EXCLUDED below). The rehearsal root
# (infra/dfo-v2/rehearsal) runs the application image on code defaults by
# design and sits outside the apis stack, so no plan here reads it.
#
# It prints how many containers each plan covered and fails when a plan
# covers none or no plan renders the settings. A run that expects a validation
# failure covers only the containers its partial plan reached. Init downloads the google
# provider, so set TF_PLUGIN_CACHE_DIR to reuse one.
#
# checks.yml runs it whole on every pull request through scripts/run-tests.sh,
# with terraform installed. Without terraform on PATH only the first two
# checks run. To run it by hand:
#   scripts/apis-settings-parity.test.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EXCLUDED='["google_cloud_run_v2_service.parser"]'

# The quoted value one tfvars file gives a variable, or nothing.
setting() { sed -n "s/^$1 *= *\"\([^\"]*\)\".*$/\1/p" "$2" 2>/dev/null | head -n1; }

# A caller mints its token for the URL it calls, and the API refuses a token for
# any other audience, another URL of the same service included. The website's
# pages post to /v2 through its gateway, which forwards the browser's Origin,
# and the API refuses a /v2 POST from an Origin its list lacks.
failed=0
audiences=0
origins=0
for dir in "$ROOT"/infra/dfo-*/apis; do
    name="${dir#"$ROOT"/}"
    env="$(dirname "$dir")"
    origin="$(setting website_url "$env/website/env.auto.tfvars")"
    [ -n "$origin" ] || { echo "FAIL: ${env#"$ROOT"/}/website/env.auto.tfvars sets no website_url"; failed=1; }
    audience_found=0
    origin_found=0
    for f in "$dir"/*.tfvars; do
        audience="$(setting datasets_service_token_audience "$f")"
        if [ -n "$audience" ]; then
            audience_found=1
            audiences=$((audiences + 1))
            for caller in "ai dfo_apis_url" "website search_api_base"; do
                url="$(setting "${caller#* }" "$env/${caller% *}/env.auto.tfvars")"
                [ "$url" = "$audience" ] && continue
                echo "FAIL: ${f#"$ROOT"/} sets the audience $audience, and ../${caller% *} ${caller#* } is $url"
                failed=1
            done
        fi
        list="$(setting dfo_cors_origins "$f")"
        [ -n "$list" ] || continue
        origin_found=1
        origins=$((origins + 1))
        tr ',' '\n' <<<"$list" | sed 's/^ *//; s/ *$//' | grep -qxF "$origin" || {
            echo "FAIL: ${f#"$ROOT"/} dfo_cors_origins does not list $origin"
            failed=1
        }
    done
    [ "$audience_found" -eq 1 ] || { echo "FAIL: no tfvars file of $name sets datasets_service_token_audience"; failed=1; }
    [ "$origin_found" -eq 1 ] || { echo "FAIL: no tfvars file of $name sets dfo_cors_origins"; failed=1; }
done
echo "token audience: checked $audiences values against the ai and website roots"
echo "website origin: checked $origins lists against the website roots"
[ "$audiences" -gt 0 ] || { echo "FAIL: no apis root found"; exit 1; }
[ "$failed" -eq 0 ] || exit 1

if ! command -v terraform >/dev/null; then
    echo "skip apis settings parity: terraform not on PATH"
    exit 0
fi

# Reads `terraform test -json -verbose` output on stdin. Prints one line per
# plan and exits non-zero on any mismatch or on a plan with no containers.
check='
  [inputs | select(.type == "test_plan") | .test_plan
   | select(.output_changes.v2_container_env != null)
   | .output_changes.v2_container_env.after as $want
   | [.resource_changes[]
      | select(.mode == "managed" and .change.after != null)
      | select(.type == "google_cloud_run_v2_service" or .type == "google_cloud_run_v2_job")
      | select(.address | sub("\\[[^]]*\\]$"; "") as $a | $excluded | index($a) | not)
      | .address as $address
      | (.change.after.template[0] | (.template[0] // .)).containers[]
      | {address: $address,
         env: ([.env[]? | {key: .name, value: .value}] | from_entries)}
      | .env as $env
      | .wrong = [($want | keys[] | select($env[.] != $want[.])),
                  ($env | keys[] | . as $name
                   | select(startswith("DFO_V2_") and ($want | has($name) | not))
                   | "\(.) set outside v2_container_env")]
     ] as $containers
   | {count: ($containers | length),
      wrong: [$containers[] | select(.wrong | length > 0) | "\(.address): \(.wrong | join(", "))"]}]
  | (.[] | "covered \(.count) containers" + (if (.wrong | length) > 0 then "; mismatched " + (.wrong | join("; ")) else "" end)),
    (if length == 0 or any(.[]; .count == 0 or (.wrong | length) > 0)
     then error("v2 settings differ between apis containers, or a plan covered no containers")
     else empty end)
'


# Each root initialises into a data directory of this run's own, so a
# parallel script initialising the same root cannot leave this one a
# half-written .terraform. The directories go when the script exits.
DATA="$(mktemp -d)"
trap 'rm -rf "$DATA"' EXIT
# Run in the root's directory: point TF_DATA_DIR at the root's data directory,
# initialising it on first use.
use_data_dir() {
    TF_DATA_DIR="$DATA/$(basename "$(dirname "$PWD")")-$(basename "$PWD")"
    export TF_DATA_DIR
    [ -d "$TF_DATA_DIR" ] || terraform init -backend=false -lockfile=readonly -input=false -no-color >/dev/null
}

failed=0
run() {
    local dir="$1"
    shift
    echo "== ${dir#"$ROOT"/} $*"
    (
        cd "$dir"
        use_data_dir
        terraform test -json -verbose "$@" | jq -rn --argjson excluded "$EXCLUDED" "$check"
    ) || { echo "FAIL: ${dir#"$ROOT"/} $*"; failed=1; }
}

run "$ROOT/infra/dfo-dev/apis" -test-directory=tests/settings
run "$ROOT/infra/dfo-prod/apis" -test-directory=tests/settings
run "$ROOT/infra/dfo-v2/apis" -test-directory=tests/settings
run "$ROOT/infra/dfo-v2/apis" -test-directory=tests/consumers -var-file=readonly.tfvars -var-file=consumers.tfvars

exit "$failed"
