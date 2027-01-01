#!/usr/bin/env bash
# Scenario tests for check-edge-cache.sh against a stub `curl`, so nothing reaches the edge.
set -euo pipefail

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/check-edge-cache.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/bin"
export STUB_LOG="$WORK/calls.log" STUB_QUEUE="$WORK/queue" STUB_COUNT="$WORK/count"

# Prints $STUB_QUEUE/N on its Nth call, and exits 22 when that file says FAIL or, under
# --fail-with-body, has a 4xx or 5xx status. SELECTOR answers as the website's /file selector does:
# 200 when the call sends an Origin header, else dfo-apis' 302 to storage.
cat >"$WORK/bin/curl" <<'STUB'
#!/usr/bin/env bash
echo "curl $*" >>"$STUB_LOG"
n=$(($(cat "$STUB_COUNT") + 1))
echo "$n" >"$STUB_COUNT"
[ "$(cat "$STUB_QUEUE/$n")" = "FAIL" ] && exit 22
if [ "$(cat "$STUB_QUEUE/$n")" = "SELECTOR" ]; then
    case " $* " in
    *" -H Origin: "*) printf 'HTTP/2 200\nCF-Cache-Status: DYNAMIC\nAccess-Control-Allow-Origin: *\n\n' ;;
    *) printf 'HTTP/2 302\nCF-Cache-Status: DYNAMIC\nLocation: https://storage.googleapis.com/b/o\n\n' ;;
    esac >"$STUB_QUEUE/$n"
fi
sed 's/$/\r/' "$STUB_QUEUE/$n"
case " $* " in *" --fail-with-body "*) head -n 1 "$STUB_QUEUE/$n" | grep -qE '^HTTP/[0-9.]+ [45]' && exit 22 ;; esac
exit 0
STUB
chmod +x "$WORK/bin/curl"
export PATH="$WORK/bin:$PATH"
[ "$(command -v curl)" = "$WORK/bin/curl" ] || { echo "curl stub not first on PATH" >&2; exit 1; }

FILE=/api/datasets/spec_a/cv_0123/files/sha256:ff
SELECTOR="/api/datasets/spec_a/cv_0123/file?format=csv"
failures=0

# run <queue entries...>: one response per entry. "FAIL" is a curl failure, "SELECTOR" the
# selector's answer, "TAG:<status>" a response with Cache-Tag, "<status>" one with no
# Access-Control-Allow-Origin, "<status>@<value>" one with that value, and "<code>:<status>" one
# with that HTTP code.
ARGS=()
run() {
    : >"$STUB_LOG"
    rm -rf "$STUB_QUEUE"
    mkdir "$STUB_QUEUE"
    echo 0 >"$STUB_COUNT"
    local s n=0
    for s in "$@"; do
        n=$((n + 1))
        case "$s" in
        FAIL | SELECTOR) echo "$s" >"$STUB_QUEUE/$n" ;;
        TAG:*) printf 'HTTP/2 200\ncache-tag: cv_0123\ncf-cache-status: %s\n\n' "${s#TAG:}" >"$STUB_QUEUE/$n" ;;
        [0-9][0-9][0-9]:*) printf 'HTTP/2 %s\nCF-Cache-Status: %s\n\n' "${s%%:*}" "${s#*:}" >"$STUB_QUEUE/$n" ;;
        *@*) printf 'HTTP/2 200\nCF-Cache-Status: %s\nAccess-Control-Allow-Origin: %s\n\n' "${s%%@*}" "${s#*@}" >"$STUB_QUEUE/$n" ;;
        *) printf 'HTTP/2 200\nCF-Cache-Status: %s\n\n' "$s" >"$STUB_QUEUE/$n" ;;
        esac
    done
    set +e
    out="$("$SCRIPT" ${ARGS[@]+"${ARGS[@]}"} "$FILE" "$SELECTOR" 2>&1)"
    status=$?
    set -e
    calls="$(cat "$STUB_LOG")"
}

APEX=https://developmentfinance.org
PREVIEW=https://preview.developmentfinance.org
FOREIGN=https://example.org

variants() {
    VARIANTS=("$1@*" "$2@*" "$3@*" "$4@*" "$5@*" "$6@*" "$7@*" "$8@*")
}
happy() {
    variants MISS HIT MISS HIT MISS HIT MISS HIT
    HAPPY=("${VARIANTS[@]}" "${VARIANTS[@]}" "MISS@*" "HIT@*" BYPASS BYPASS DYNAMIC SELECTOR)
}

failures=0

check() {
    local label="$1" ok="$2"
    if [ "$ok" = true ]; then
        echo "ok: $label"
    else
        echo "FAIL: $label"
        printf '%s\n' "$out" | sed 's/^/    out: /'
        printf '%s\n' "$calls" | sed 's/^/    log: /'
        failures=$((failures + 1))
    fi
}

is() { [ "$1" = "$2" ] && echo true || echo false; }
says() { [[ "$out" == *"$1"* ]] && echo true || echo false; }

# HAPPY has one response for each of the 22 requests: 0-15 are the file and manifest variants, 16-17
# the v1 manifest, 18 the Authorization read, 19 the X-API-Key read, 20 the HEAD and 21 the
# selector.
happy
run "${HAPPY[@]}"
check "expected statuses exit 0" "$(is "$status" 0)"
check "all checks counted" "$(says "43 checks, 0 failed.")"
check "manifest path derived" "$(says "first GET /api/datasets/spec_a/cv_0123, no Origin: MISS")"
check "v1 manifest path derived" "$(says "first GET /api/v1/datasets/spec_a/cv_0123, no Origin: MISS")"
check "each origin is sent on four file and manifest reads" "$(is "$(grep -c -- "-H Origin: $APEX " <<<"$calls") $(grep -c -- "-H Origin: $PREVIEW " <<<"$calls") $(grep -v -- "$SELECTOR" <<<"$calls" | grep -c -- "-H Origin: $FOREIGN ")" "4 4 4")"
check "the selector is read once, with Origin: $FOREIGN" "$(is "$(grep -c -- "$SELECTOR" <<<"$calls") $(grep -- "$SELECTOR" <<<"$calls" | grep -c -- "-H Origin: $FOREIGN ")" "1 1")"
check "only one read sends Authorization" "$(is "$(grep -c -- '-H Authorization:' <<<"$calls")" 1)"
check "only one read sends X-API-Key" "$(is "$(grep -c -- '-H X-API-Key:' <<<"$calls")" 1)"
check "only one read is a HEAD" "$(is "$(grep -c -- ' -I' <<<"$calls")" 1)"

happy
HAPPY[0]=HIT
run "${HAPPY[@]}"
check "a first HIT exits 1" "$(is "$status" 1)"
check "a first HIT is named" "$(says "got HIT, want MISS")"

happy
HAPPY[3]="BYPASS@*"
run "${HAPPY[@]}"
check "a cross-origin BYPASS exits 1" "$(is "$status" 1)"
check "a cross-origin BYPASS is named" "$(says "second GET $FILE, $APEX: got BYPASS, want HIT")"
happy
HAPPY[7]="MISS@*"
run "${HAPPY[@]}"
check "a foreign-origin variant never stored exits 1" "$(is "$status" 1)"
check "a foreign-origin variant never stored is named" "$(says "second GET $FILE, $FOREIGN: got MISS, want HIT")"

happy
HAPPY[4]="MISS@$PREVIEW"
run "${HAPPY[@]}"
check "an echoed Access-Control-Allow-Origin exits 1" "$(is "$status" 1)"
check "an echoed Access-Control-Allow-Origin is named" "$(says "$PREVIEW Access-Control-Allow-Origin: got $PREVIEW, want *")"
happy
HAPPY[2]=MISS
run "${HAPPY[@]}"
check "a missing Access-Control-Allow-Origin exits 1" "$(is "$status" 1)"
check "a missing Access-Control-Allow-Origin is named" "$(says "got none, want *")"
happy
HAPPY[0]=MISS
run "${HAPPY[@]}"
check "a missing Access-Control-Allow-Origin with no Origin exits 1" "$(is "$status" 1)"
happy
HAPPY[6]="MISS@$FOREIGN"
run "${HAPPY[@]}"
check "an echoed foreign origin exits 1" "$(is "$status" 1)"

happy
HAPPY[18]=HIT
run "${HAPPY[@]}"
check "an authenticated HIT exits 1" "$(is "$status" 1)"
check "an authenticated HIT is named" "$(says "with Authorization: got HIT, want BYPASS DYNAMIC")"

happy
HAPPY[19]=HIT
run "${HAPPY[@]}"
check "an X-API-Key HIT exits 1" "$(is "$status" 1)"
check "an X-API-Key HIT is named" "$(says "with X-API-Key cache status: got HIT, want BYPASS DYNAMIC")"
happy
HAPPY[19]=401:BYPASS
run "${HAPPY[@]}"
check "an X-API-Key 401 exits 0" "$(is "$status" 0)"
check "an X-API-Key 401 prints both statuses" "$(says "with X-API-Key cache status: BYPASS")"
check "an X-API-Key 401 prints its HTTP status" "$(says "with X-API-Key HTTP status: 401")"
happy
HAPPY[19]=500:BYPASS
run "${HAPPY[@]}"
check "an X-API-Key 500 exits 1" "$(is "$status" 1)"
check "an X-API-Key 500 is named" "$(says "with X-API-Key HTTP status: got 500, want 200 401")"

happy
HAPPY[20]=HIT
run "${HAPPY[@]}"
check "a cached HEAD exits 1" "$(is "$status" 1)"
check "a cached HEAD is named" "$(says "HEAD /api/v1/datasets/spec_a/cv_0123: got HIT, want DYNAMIC")"

# The origin may refuse a HEAD (dfo-apis answers 405), and the check still passes.
happy
HAPPY[20]=405:DYNAMIC
run "${HAPPY[@]}"
check "a refused uncached HEAD exits 0" "$(is "$status" 0)"
check "a refused uncached HEAD passes" "$(says "ok: HEAD /api/v1/datasets/spec_a/cv_0123: DYNAMIC")"
happy
HAPPY[0]=405:MISS
run "${HAPPY[@]}"
check "a refused GET exits 1" "$(is "$status" 1)"
check "a refused GET is named" "$(says "did not answer 2xx or 3xx")"

happy
HAPPY[21]=302:DYNAMIC
run "${HAPPY[@]}"
check "a selector redirect exits 1" "$(is "$status" 1)"
check "a selector redirect is named" "$(says "$SELECTOR, $FOREIGN HTTP status: got 302, want 200")"
happy
HAPPY[21]="HIT@*"
run "${HAPPY[@]}"
check "a cached selector exits 1" "$(is "$status" 1)"
check "a cached selector is named" "$(says "got HIT, want DYNAMIC")"
happy
HAPPY[21]=DYNAMIC
run "${HAPPY[@]}"
check "a selector with no Access-Control-Allow-Origin exits 1" "$(is "$status" 1)"
check "a selector with no Access-Control-Allow-Origin is named" "$(says "$SELECTOR, $FOREIGN Access-Control-Allow-Origin: got none, want *")"

happy
HAPPY[0]=TAG:MISS
run "${HAPPY[@]}"
check "a visible Cache-Tag exits 1" "$(is "$status" 1)"
check "a visible Cache-Tag is named" "$(says "shows a Cache-Tag header")"

happy
HAPPY[8]=FAIL
run "${HAPPY[@]}"
check "a failed request exits 1" "$(is "$status" 1)"
check "a failed request is named" "$(says "got error, want MISS")"
check "later checks still run" "$(is "$(grep -c '^curl' <<<"$calls")" 22)"

# Nine reads: four Origin values for the file and the manifest, and the v1 manifest once.
ARGS=(--after-purge)
run "MISS@*" "MISS@*" "MISS@*" "MISS@*" "MISS@*" "MISS@*" "MISS@*" "MISS@*" "MISS@*"
check "after-purge MISS on every variant exits 0" "$(is "$status" 0)"
check "after-purge sends nine reads" "$(is "$(grep -c '^curl' <<<"$calls")" 9)"
run "MISS@*" "MISS@*" "HIT@*" "MISS@*" "MISS@*" "MISS@*" "MISS@*" "MISS@*" "MISS@*"
check "after-purge HIT exits 1" "$(is "$status" 1)"
check "after-purge HIT is named" "$(says "got HIT, want MISS")"
ARGS=()

ARGS=(--revoked)
run 410:MISS 410:MISS 410:MISS 410:MISS 410:MISS 410:DYNAMIC 410:MISS 410:MISS 410:MISS
check "revoked 410 MISS on every variant exits 0" "$(is "$status" 0)"
check "revoked sends nine reads" "$(is "$(grep -c '^curl' <<<"$calls")" 9)"
run 410:MISS 410:MISS 410:HIT 410:MISS 410:MISS 410:MISS 410:MISS 410:MISS 410:MISS
check "revoked 410 HIT exits 1" "$(is "$status" 1)"
check "revoked 410 HIT is named" "$(says "got 410, cache HIT, want 410 and not HIT or STALE")"
run 410:MISS 410:MISS 410:STALE 410:MISS 410:MISS 410:MISS 410:MISS 410:MISS 410:MISS
check "revoked 410 STALE exits 1" "$(is "$status" 1)"
run 410:MISS 410:MISS 410:MISS 410:MISS 410:MISS 410:MISS 410:MISS 410:MISS 200:MISS
check "revoked 200 exits 1" "$(is "$status" 1)"
check "revoked 200 is named" "$(says "got 200, cache MISS")"
ARGS=()

: >"$STUB_LOG"
set +e
out="$("$SCRIPT" /api/datasets/spec_a/cv_0123 "$SELECTOR" 2>&1)"
status=$?
set -e
calls="$(cat "$STUB_LOG")"
check "a manifest path as file-path exits 2" "$(is "$status" 2)"
check "a manifest path as file-path sends nothing" "$(is "$calls" "")"
set +e
out="$("$SCRIPT" 2>&1)"
status=$?
set -e
calls="$(cat "$STUB_LOG")"
check "no arguments exits 2" "$(is "$status" 2)"
check "no arguments names the usage" "$(says "usage: check-edge-cache.sh")"
check "no arguments sends nothing" "$(is "$calls" "")"

if [ "$failures" -gt 0 ]; then
    echo "$failures check(s) failed."
    exit 1
fi
echo "All checks passed."
