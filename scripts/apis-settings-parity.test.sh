#!/usr/bin/env bash
# Six checks on the apis v2 settings.
#
# Overlay keys, with no terraform needed: every tfvars file under
# infra/dfo-*/apis that sets v2_settings names exactly the keys of
# dfo-v2/apis/env.auto.tfvars, so an overlay that restates the map cannot drop
# a key added later.
#
# Off values, with no terraform needed: each environment's env.auto.tfvars
# sets every key to its value in OFF below, the value the application reads
# when the variable is unset, with DATASETS_PRINCIPAL_SOURCE on "account" or
# not, or, in dfo-prod and dfo-dev, to one of the states a turn-on passes
# through on the way to the map of dfo-prod/apis/v2-on.tfvars. The state must
# follow from the one at the revision before the edit, so no edit skips a step.
# OFF is this repository's record of those defaults, and the container check
# below makes each tfvars value the one every container renders.
#
# Production's map, with no terraform needed: dfo-v2/apis/consumers.tfvars sets
# every key to its value in dfo-prod/apis/v2-on.tfvars, apart from the keys
# V2_DIFFERS below names with a reason, so v2 tests what production runs.
#
# Token audience, with no terraform needed: each environment's apis tfvars set
# datasets_service_token_audience, and every value is the URL its ai and website
# roots call the API at, which is the audience those services mint their token
# for.
#
# Website origin, with no terraform needed: a tfvars file that mounts /v2
# search or datasets lists its environment's website origin in
# dfo_cors_origins.
#
# Container parity, with terraform: every Cloud Run container in the apis
# stack that runs the application image carries every entry of the plan's
# v2_settings input, read from the stack's v2_settings output, and of the
# principal group in its v2_container_env output: each key present, each value
# equal to the input's. No container may set a DFO_V2_* variable the map does
# not name. In a plan whose principal source is account, every container must
# also carry a non-empty DATASETS_SERVICE_TOKEN_AUDIENCE. It plans each apis root with mocked providers
# (tests/settings in dfo-dev, dfo-prod and dfo-v2, where dfo-v2 adds an
# account-mode run) and reads every
# google_cloud_run_v2_service and google_cloud_run_v2_job from the plan, so a
# new Job is covered without being named here. The dfo-v2 root also plans
# readonly.tfvars with consumers.tfvars, the overlay it runs with
# (tests/consumers), and the dfo-prod root plans v2-on.tfvars with stand-in
# owner values (tests/v2on), whole and in the two states with settings off, so
# the takedown Job and the values those overlays turn on are covered too.
#
# The search query parser service runs another repository's image and is the
# one container left out (EXCLUDED below). The rehearsal root
# (infra/dfo-v2/rehearsal) runs the application image on code defaults by
# design and sits outside the apis stack, so no plan here reads it.
#
# It prints how many containers each plan covered and fails when a plan
# covers none or no plan renders the map. A run that expects a validation
# failure renders no map and is not counted. Init downloads the google
# provider, so set TF_PLUGIN_CACHE_DIR to reuse one.
#
# checks.yml runs it whole on every pull request through scripts/run-tests.sh,
# with terraform installed. Without terraform on PATH only the first five
# checks run. To run it by hand:
#   scripts/apis-settings-parity.test.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EXCLUDED='["google_cloud_run_v2_service.parser"]'

# The keys of the v2_settings block in one tfvars file, sorted, one per line.
map_keys() {
    awk '/^v2_settings = \{/ { inside = 1; next } inside && /^\}/ { inside = 0 } inside { print $1 }' "$1" | sort
}

base="$ROOT/infra/dfo-v2/apis/env.auto.tfvars"
base_keys="$(map_keys "$base")"
[ -n "$base_keys" ] || { echo "FAIL: no v2_settings keys in ${base#"$ROOT"/}"; exit 1; }
overlays=0
overlay_failed=0
for f in "$ROOT"/infra/dfo-*/apis/*.tfvars; do
    grep -q '^v2_settings = {' "$f" || continue
    overlays=$((overlays + 1))
    if [ "$(map_keys "$f")" != "$base_keys" ]; then
        echo "FAIL: ${f#"$ROOT"/} names other v2_settings keys than ${base#"$ROOT"/}:"
        diff <(echo "$base_keys") <(map_keys "$f") || true
        overlay_failed=1
    fi
done
echo "overlay keys: checked $overlays files against $(echo "$base_keys" | wc -l | tr -d ' ') keys"
[ "$overlays" -gt 0 ] || { echo "FAIL: no tfvars file sets v2_settings"; exit 1; }
[ "$overlay_failed" -eq 0 ] || exit 1

# Every v2 setting with the value the application reads when it is unset.
OFF='DFO_V2_MOUNT_SERVICE=false
DFO_V2_MOUNT_DATASETS=false
DFO_V2_MOUNT_JOBS=false
DFO_V2_MOUNT_SEARCH=false
DFO_V2_MOUNT_GRAPH=false
DFO_V2_MOUNT_COMPONENTS=false
DFO_V2_COMPONENT_WRITES=false
DFO_V2_IDENTITY=false
DFO_V2_KEEPING=false
DFO_V2_DEFINITION_ROWS=false
DFO_V2_ANSWER_MEMO=false
DFO_V2_LIVE_SLOT_PASS=false
DFO_V2_ANSWER_SHARES=false
DFO_V2_DAILY_LIMIT_SCALE=1
DFO_EMIT_V2_PATHS=false
DFO_TAKEDOWN_COMPONENTS=false
DFO_SEARCH_CACHE_LAYERS=all
DFO_ADMISSION=modules
DATASETS_PRINCIPAL_SOURCE=secret'
off_keys="$(echo "$OFF" | cut -d= -f1 | sort)"
if [ "$off_keys" != "$base_keys" ]; then
    echo "FAIL: OFF names other keys than ${base#"$ROOT"/}:"
    diff <(echo "$base_keys") <(echo "$off_keys") || true
    exit 1
fi
off_values() {
    awk '/^v2_settings = \{/ { inside = 1; next } inside && /^\}/ { inside = 0 }
        inside { gsub(/"/, "", $3); print $1 "=" $3 }' "$1" | sort
}
# Any root may hold one of two states with v2 off, and dfo-prod and dfo-dev turn
# v2 on in steps through three more, to the one map in dfo-prod's v2-on.tfvars.
# Each is made from OFF or from that file here, so no copy can fall behind:
#   off      every setting off
#   accounts every setting off but DATASETS_PRINCIPAL_SOURCE, which is "account"
#   mounted  v2-on.tfvars with the settings in LAST off
#   on       v2-on.tfvars whole
#   closed   v2-on.tfvars with DFO_V2_IDENTITY off, which stops new version 2
#            definitions
# LAST names the settings that wait for maintenance runs on the image that
# serves, with the rest of v2 on (dfo-apis deploy/README.md, "The identity
# version 2 setting").
LAST='DFO_V2_DEFINITION_ROWS DFO_V2_IDENTITY DFO_V2_LIVE_SLOT_PASS'
# The KEY=value lines on stdin with each setting named in the arguments off.
with_off() {
    local values name
    values="$(cat)"
    for name in "$@"; do
        grep -qx "$name=true" <<<"$values" || { echo "FAIL: v2-on.tfvars does not turn $name on" >&2; return 1; }
        values="${values/$name=true/$name=false}"
    done
    echo "$values"
}
# The state of a map: $1 holds its KEY=value lines, $2 those of v2-on.tfvars, or
# nothing for a root that never turns v2 on in env.auto.tfvars. A key the map lacks is off, as the application reads
# it, so a map from before a setting existed is still off.
state_of() {
    local mounted closed
    case "$(comm -23 <(sort <<<"$1") <(echo "$OFF" | sort) | sed '/^$/d')" in
        '') echo off; return ;;
        DATASETS_PRINCIPAL_SOURCE=account) echo accounts; return ;;
    esac
    [ -n "$2" ] || { echo none; return; }
    # shellcheck disable=SC2086 # LAST is a list of names
    mounted="$(with_off $LAST <<<"$2")" && closed="$(with_off DFO_V2_IDENTITY <<<"$2")" || return 1
    case "$1" in
        "$2") echo on ;;
        "$mounted") echo mounted ;;
        "$closed") echo closed ;;
        *) echo none ;;
    esac
}
# The states an edit may move to from the one before it. Any state may go to off
# or accounts.
next_states() {
    case "$1" in
        off | accounts) echo off accounts mounted ;;
        mounted) echo mounted on off accounts ;;
        on) echo on closed off accounts ;;
        closed) echo closed on off accounts ;;
    esac
}
# One file at the revision the edit starts from, or nothing where that revision
# lacks it.
at_base() {
    [ -z "$(git -C "$ROOT" ls-tree --name-only "$BASE" -- "$1")" ] || git -C "$ROOT" show "$BASE:$1"
}
# checks.yml sets V2_SETTINGS_BASE to the commit a pull request merges into. By
# hand it is where the branch left main, the branch production applies from, so
# set it to origin/dev to check an edit to dev's map.
BASE="${V2_SETTINGS_BASE:-$(git -C "$ROOT" merge-base HEAD origin/main 2>/dev/null || true)}"
ON=infra/dfo-prod/apis/v2-on.tfvars
roots=0
states=
off_failed=0
for f in "$ROOT"/infra/dfo-*/apis/env.auto.tfvars; do
    roots=$((roots + 1))
    name="${f#"$ROOT"/}"
    on_values=
    case "$name" in infra/dfo-prod/* | infra/dfo-dev/*) on_values="$(off_values "$ROOT/$ON")" ;; esac
    values="$(off_values "$f")"
    state="$(state_of "$values" "$on_values")" || exit 1
    states="$states ${name%/apis/*}=$state"
    if [ "$state" = none ]; then
        echo "FAIL: $name sets v2_settings to no state a turn-on passes through. Against the off map:"
        diff <(echo "$OFF" | sort) <(echo "$values") || true
        [ -z "$on_values" ] || { echo "Against v2-on.tfvars:"; diff <(echo "$on_values") <(echo "$values") || true; }
        off_failed=1
        continue
    fi
    # Every state may go to these two, so only the others need the state before.
    case "$state" in off | accounts) continue ;; esac
    if [ -z "$BASE" ] || ! git -C "$ROOT" cat-file -e "$BASE^{commit}" 2>/dev/null; then
        echo "FAIL: $name is $state, and the revision before the edit [$BASE] cannot be read. Set V2_SETTINGS_BASE to the commit it starts from"
        off_failed=1
        continue
    fi
    before_values="$(at_base "$name" | off_values /dev/stdin)"
    before_on="$(at_base "$ON" | off_values /dev/stdin)"
    before="$(state_of "$before_values" "$before_on")" || exit 1
    case " $(next_states "$before") " in
        *" $state "*) ;;
        *)
            echo "FAIL: $name goes from $before to $state in one edit. From $before it may go to: $(next_states "$before")"
            off_failed=1
            ;;
    esac
done
echo "off values: checked $roots roots against $(echo "$OFF" | wc -l | tr -d ' ') keys:$states"
[ "$roots" -gt 0 ] || { echo "FAIL: no apis env.auto.tfvars found"; exit 1; }
[ "$off_failed" -eq 0 ] || exit 1

# The settings where v2 differs from production's on map, one "KEY reason" a
# line, or empty when the maps agree. A listed key whose values agree fails
# too, so no line outlives its reason.
V2_DIFFERS='DFO_V2_DEFINITION_ROWS needs a clean repair-definition-rows dry run first (dfo-v2/apis/README.md)
DFO_V2_LIVE_SLOT_PASS needs one reconcile-slot-holds run first (dfo-v2/apis/README.md)
DFO_V2_DAILY_LIMIT_SCALE lets the few testers of v2 build more in a day than a production caller'
differing="$(diff <(off_values "$ROOT/infra/dfo-prod/apis/v2-on.tfvars") <(off_values "$ROOT/infra/dfo-v2/apis/consumers.tfvars") |
    sed -n 's/^[<>] \([^=]*\)=.*/\1/p' | sort -u)" || true
if [ "$differing" != "$(cut -d' ' -f1 <<<"$V2_DIFFERS" | sort)" ] || grep -qvE '^([A-Z0-9_]+ .+)?$' <<<"$V2_DIFFERS"; then
    echo "FAIL: V2_DIFFERS must name, with a reason, exactly the keys where dfo-v2/apis/consumers.tfvars differs from dfo-prod/apis/v2-on.tfvars:"
    diff <(cut -d' ' -f1 <<<"$V2_DIFFERS" | sort) <(echo "$differing") || true
    exit 1
fi
echo "production's map: v2 differs in $(grep -c . <<<"$V2_DIFFERS") listed settings"

# The token audience, with no terraform needed. A caller mints its token for the
# URL it calls, and the API refuses a token for any other audience, another URL
# of the same service included.
setting() { sed -n "s/^$1 *= *\"\([^\"]*\)\".*$/\1/p" "$2" 2>/dev/null | head -n1; }
audience_failed=0
audiences=0
for dir in "$ROOT"/infra/dfo-*/apis; do
    name="${dir#"$ROOT"/}"
    found=0
    for f in "$dir"/*.tfvars; do
        audience="$(setting datasets_service_token_audience "$f")"
        [ -n "$audience" ] || continue
        found=1
        audiences=$((audiences + 1))
        for caller in "ai dfo_apis_url" "website search_api_base"; do
            url="$(setting "${caller#* }" "$(dirname "$dir")/${caller% *}/env.auto.tfvars")"
            [ "$url" = "$audience" ] && continue
            echo "FAIL: ${f#"$ROOT"/} sets the audience $audience, and ../${caller% *} ${caller#* } is $url"
            audience_failed=1
        done
    done
    [ "$found" -eq 1 ] || { echo "FAIL: no tfvars file of $name sets datasets_service_token_audience"; audience_failed=1; }
done
echo "token audience: checked $audiences values against the ai and website roots"
[ "$audience_failed" -eq 0 ] || exit 1

# The website's origin, with no terraform needed: a tfvars file under
# infra/dfo-*/apis whose v2_settings turns DFO_V2_MOUNT_SEARCH or
# DFO_V2_MOUNT_DATASETS on must set dfo_cors_origins, in the same file, to a
# list holding the website_url of its environment's website root. The
# website's v2 pages post to /v2 through its gateway, which forwards the
# browser's Origin, and the API refuses a /v2 POST from an Origin that list
# lacks.
mount_on() {
    awk '/^v2_settings = \{/ { inside = 1; next } inside && /^\}/ { inside = 0 }
        inside && ($1 == "DFO_V2_MOUNT_SEARCH" || $1 == "DFO_V2_MOUNT_DATASETS") && $3 == "\"true\"" { found = 1 }
        END { exit found ? 0 : 1 }' "$1"
}
origin_files=0
origin_failed=0
for f in "$ROOT"/infra/dfo-*/apis/*.tfvars; do
    mount_on "$f" || continue
    origin_files=$((origin_files + 1))
    site="$(dirname "$(dirname "$f")")/website/env.auto.tfvars"
    origin="$(sed -n 's/^website_url *= *"\(.*\)".*$/\1/p' "$site" 2>/dev/null | head -n1)"
    list="$(sed -n 's/^dfo_cors_origins *= *"\(.*\)".*$/\1/p' "$f" | head -n1)"
    if [ -z "$origin" ]; then
        echo "FAIL: ${site#"$ROOT"/} sets no website_url for ${f#"$ROOT"/} to list"
        origin_failed=1
    elif ! tr ',' '\n' <<<"$list" | sed 's/^ *//; s/ *$//' | grep -qxF "$origin"; then
        echo "FAIL: ${f#"$ROOT"/} mounts /v2 search or datasets and its dfo_cors_origins does not list $origin"
        origin_failed=1
    fi
done
echo "website origin: checked $origin_files files that mount /v2 search or datasets"
[ "$origin_files" -gt 0 ] || { echo "FAIL: no apis tfvars file mounts /v2 search or datasets"; exit 1; }
[ "$origin_failed" -eq 0 ] || exit 1

if ! command -v terraform >/dev/null; then
    echo "skip apis settings parity: terraform not on PATH"
    exit 0
fi

# Reads `terraform test -json -verbose` output on stdin. Prints one line per
# plan and exits non-zero on any mismatch or on a plan with no containers.
check='
  [inputs | select(.type == "test_plan") | .test_plan
   | select(.output_changes.v2_container_env != null)
   | .output_changes.v2_settings.after as $settings
   | (.output_changes.v2_container_env.after + $settings) as $want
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
                   | select(startswith("DFO_V2_") and ($settings | has($name) | not))
                   | "\(.) set outside v2_settings"),
                  (if $want.DATASETS_PRINCIPAL_SOURCE == "account"
                      and (($env.DATASETS_SERVICE_TOKEN_AUDIENCE // "") == "")
                   then "DATASETS_SERVICE_TOKEN_AUDIENCE empty in account mode" else empty end)]
     ] as $containers
   | {count: ($containers | length), source: $want.DATASETS_PRINCIPAL_SOURCE,
      wrong: [$containers[] | select(.wrong | length > 0) | "\(.address): \(.wrong | join(", "))"]}]
  | (.[] | "covered \(.count) containers (\(.source) authority)" + (if (.wrong | length) > 0 then "; mismatched " + (.wrong | join("; ")) else "" end)),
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
run "$ROOT/infra/dfo-prod/apis" -test-directory=tests/v2on -var-file=v2-on.tfvars
# The two states between, as v2-on.tfvars with those lines off.
for state in mounted closed; do
    names=DFO_V2_IDENTITY
    [ "$state" = closed ] || names="$LAST"
    sed -E "s/^(  (${names// /|}) *= )\"true\"$/\1\"false\"/" "$ROOT/infra/dfo-prod/apis/v2-on.tfvars" >"$DATA/$state.tfvars"
    if [ "$(state_of "$(off_values "$DATA/$state.tfvars")" "$(off_values "$ROOT/infra/dfo-prod/apis/v2-on.tfvars")")" != "$state" ]; then
        echo "FAIL: the $state map made for the plan is not in that state"
        failed=1
    fi
    run "$ROOT/infra/dfo-prod/apis" -test-directory=tests/v2on -var-file="$DATA/$state.tfvars"
done
run "$ROOT/infra/dfo-v2/apis" -test-directory=tests/consumers -var-file=readonly.tfvars -var-file=consumers.tfvars

# dfo-prod/apis/v2-on.tfvars holds placeholders for the values only the owner
# supplies. Planned as committed, each one must fail its own validation.
echo "== infra/dfo-prod/apis v2-on.tfvars placeholders"
(
    cd "$ROOT/infra/dfo-prod/apis"
    use_data_dir
    out="$(terraform test -test-directory=tests/settings -var-file=v2-on.tfvars -no-color 2>&1)" && {
        echo "FAIL: v2-on.tfvars passed validation with its placeholders"
        exit 1
    }
    missing=0
    for v in token_verify_keys_version datasets_takedown_image \
        datasets_takedown_operators datasets_edge_purge_token_version datasets_edge_purge_zone_id; do
        line="$(grep -n "^$v " v2-on.tfvars | cut -d: -f1)"
        if [ -z "$line" ] || ! grep -q "on v2-on.tfvars line $line:" <<<"$out"; then
            echo "FAIL: no validation failure for $v"
            missing=1
        fi
    done
    [ "$missing" -eq 0 ] && echo "refused all 5 placeholders"
    exit "$missing"
) || failed=1

exit "$failed"
