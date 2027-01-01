#!/usr/bin/env bash
# Checks the order in which dfo-dev and dfo-prod turn v2 on and back across
# the API, the assistant and the website. docs/switch-to-v2.md gives the steps.
#
# Each service's env.auto.tfvars puts it in one state:
#   apis     off, mounted, unlinked, on or closed, whose maps
#            apis-settings-parity.test.sh checks. Here the last three count
#            as serving, since each serves every /v2 route, or as linking
#            while DFO_EMIT_V2_PATHS is on.
#   ai       off, or on with all three harness_v2 switches. The assistant
#            refuses to start with some of them.
#   website  off, kept or on. on is every website_v2 switch. kept is the four
#            in KEPT, the ones that stay on when the website goes back to
#            version 1 pages, so accounts, tokens and v2 links go on working.
#
# Together the three must be at one of these stages, and an edit moves one
# service, so each apply finishes before the next service depends on it, apart
# from the edits in JOINED below:
#   1. the API off or mounted, the rest off
#   2. the API serving
#   3. and the website kept
#   4. and the assistant on
#   5. and the website on
# The API may be linking from stage 3 on.
#
# An assistant on before the API serves fails every chart. A website on before
# the assistant posts v2 requests to an assistant that stores version 1 charts.
# An API taken back first leaves both without a server. An API linking before
# the website is kept gives readers /v2 links that answer 404.
#
# The transitions table below runs first, so the rule is tested while every
# environment is off. checks.yml runs this on every pull request through
# scripts/run-tests.sh. To run it by hand:
#   scripts/v2-switch-order.test.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/v2-settings-lib.sh
. "$ROOT/scripts/v2-settings-lib.sh"

KEPT='component_accounts_enabled components_enabled versions_enabled visitor_tokens_enabled'

# switches <map name>: the names set to true in that map of the tfvars on
# stdin, sorted, on one line. `terraform fmt` puts one entry on each line.
switches() {
    awk -v map="$1" '
        $1 == map && $2 == "=" { inside = 1; next }
        inside && /^}/ { inside = 0 }
        inside && $2 == "=" && ($3 == "true" || $3 == "\"true\"") { print $1 }' | sort | paste -sd' ' -
}
ALL_AI="$(switches harness_v2 <"$ROOT/infra/dfo-v2/ai/env.auto.tfvars")"
ALL_WEBSITE="$(switches website_v2 <"$ROOT/infra/dfo-v2/website/env.auto.tfvars")"
[ "$(wc -w <<<"$ALL_AI")" -eq 3 ] && [ "$(wc -w <<<"$ALL_WEBSITE")" -eq 10 ] || {
    echo "FAIL: dfo-v2 should turn on 3 assistant and 10 website switches, and this reads [$ALL_AI] and [$ALL_WEBSITE]"
    exit 1
}

# state <service>: the state of the tfvars on stdin.
state() {
    local on
    case "$1" in
        apis)
            on=" $(switches v2_settings) "
            case "$on" in
                *" DFO_EMIT_V2_PATHS "*) echo linking ;;
                *" DFO_V2_DEFINITION_ROWS "*) echo serving ;;
                *) echo off ;;
            esac
            ;;
        ai)
            on="$(switches harness_v2)"
            case "$on" in "") echo off ;; "$ALL_AI") echo on ;; *) echo "[$on]" ;; esac
            ;;
        website)
            on="$(switches website_v2)"
            case "$on" in "") echo off ;; "$KEPT") echo kept ;; "$ALL_WEBSITE") echo on ;; *) echo "[$on]" ;; esac
            ;;
    esac
}

# The edits that may move two services. In the first, the assistant that serves
# ignores its switches until the v2 release, so it does not depend on the
# website's apply. The other two are one edit and its revert: apply.yml applies
# apis before the website, and the API may stop linking first.
JOINED='serving off off>serving on kept
serving on kept>linking on on
linking on on>serving on kept'

# refusal "<apis> <ai> <website>" ["<the same before the edit>"]: why the
# states are out of order, or nothing.
refusal() {
    case "$1" in
        "off off off" | "serving off off" | "serving off kept" | "serving on kept" | "serving on on") ;;
        "linking off kept" | "linking on kept" | "linking on on") ;;
        *)
            echo "API, assistant and website are at [$1], which is no stage of the switch"
            return
            ;;
    esac
    [ -n "${2:-}" ] || return 0
    ! grep -qxF "$2>$1" <<<"$JOINED" || return 0
    local after before moved=0 i
    read -ra after <<<"$1"
    read -ra before <<<"$2"
    for i in 0 1 2; do
        [ "${after[i]}" = "${before[i]:-}" ] || moved=$((moved + 1))
    done
    [ "$moved" -le 1 ] || echo "one edit moves $moved services, from [$2] to [$1]. Give each its own edit, and let it apply before the next"
}

failed=0
# <expected> | <before> | <after>, each as "<API> <assistant> <website>".
while IFS='|' read -r expected before after; do
    why="$(refusal "$after" "$before")"
    [ "$expected" = "$([ -z "$why" ] && echo pass || echo refuse)" ] || {
        echo "FAIL: [$before] to [$after] should $expected: ${why:-no refusal}"
        failed=1
    }
done <<'TABLE'
pass|off off off|off off off
pass|off off off|serving off off
pass|serving off off|serving off kept
pass|serving off kept|serving on kept
pass|serving on kept|serving on on
pass|serving on on|serving on kept
pass|serving on kept|serving off kept
pass|serving off kept|serving off off
pass|serving off off|off off off
pass|serving on kept|linking on kept
pass|linking on kept|linking on on
pass|linking on on|linking on kept
pass|linking off kept|serving off kept
refuse|off off off|off on off
refuse|off off off|linking off off
refuse|serving off off|linking off kept
refuse|linking off kept|linking off off
pass|serving on kept|linking on on
pass|linking on on|serving on kept
refuse|off off off|off off kept
refuse|serving off off|serving on off
refuse|serving off kept|serving off on
refuse|serving on on|serving off on
refuse|serving on kept|serving on off
refuse|serving on on|off on on
pass|serving off off|serving on kept
refuse|serving on kept|serving off off
refuse|serving on on|serving off kept
refuse|serving off kept|serving [graph_enabled] kept
TABLE

at() {
    local env="$1" revision="${2:-}" service file
    for service in apis ai website; do
        file="infra/$env/$service/env.auto.tfvars"
        if [ -n "$revision" ]; then file_at "$revision" "$file" | state "$service"; else state "$service" <"$ROOT/$file"; fi
    done | paste -sd' ' -
}
for env in dfo-dev dfo-prod; do
    now="$(at "$env")"
    before=
    start="$(start_of "$env")" || {
        echo "FAIL: $env is at [$now], and the revision before the edit [${V2_SETTINGS_BASE:-}] cannot be read. Set V2_SETTINGS_BASE to the commit it starts from"
        failed=1
        continue
    }
    [ "$start" = applied ] || before="$(at "$env" "$start")"
    why="$(refusal "$now" "$before")"
    if [ -n "$why" ]; then
        echo "FAIL: $env: $why"
        failed=1
    else
        echo "$env: [$now]${before:+ from [$before]}"
    fi
done

# The branch a pull request merges into decides whether its edits have an order.
while read -r env branch expected; do
    got="$(V2_SETTINGS_BRANCH="$branch" V2_SETTINGS_BASE=HEAD start_of "$env")"
    [ "$got" = "$expected" ] || { echo "FAIL: $env into $branch starts from [$got], not [$expected]"; failed=1; }
done <<'TABLE'
dfo-dev dev HEAD
dfo-dev main applied
dfo-dev v2 applied
dfo-prod dev HEAD
dfo-prod main HEAD
dfo-prod v2 applied
TABLE
exit "$failed"
