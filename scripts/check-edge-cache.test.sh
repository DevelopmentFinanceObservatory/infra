#!/usr/bin/env bash
# Scenario tests for check-edge-cache.sh against a stub `curl`, so nothing
# reaches the edge. The stub answers its Nth call with the header block in
# file N of a queue directory and logs its arguments. checks.yml runs it on
# every pull request through scripts/run-tests.sh. To run it by hand:
#   scripts/check-edge-cache.test.sh
set -euo pipefail

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/check-edge-cache.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/bin"
export STUB_LOG="$WORK/calls.log" STUB_QUEUE="$WORK/queue" STUB_COUNT="$WORK/count"

# curl: prints $STUB_QUEUE/N with CRLF line ends on its Nth call, and exits
# 22, as --fail-with-body does on an error status, when that file says FAIL
# or, with --fail-with-body among its arguments, holds a 4xx or 5xx status.
# A file that says SELECTOR answers as the website's /file selector does: 200
# with Access-Control-Allow-Origin: * when the call sends an Origin header,
# and dfo-apis' 302 to storage when it sends none.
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

# run <queue entries...>: queues one response per entry, then runs the script
# on FILE and SELECTOR, with ARGS (default none) before them. An entry is
# "FAIL" for a curl failure, "SELECTOR" for the selector's answer to the
# headers sent (see the stub), "TAG:<status>" for a response carrying
# Cache-Tag, "<status>" for a response with no Access-Control-Allow-Origin, or
# "<status>@<value>" for one whose Access-Control-Allow-Origin is that value, or "<code>:<status>"
# for a response with that HTTP code.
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

# variants <status...>: the eight reads of one path, in order, each variant's
# status taken from the arguments. Every read answers Access-Control-Allow-Origin: *.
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

# 1. The edge answers as the ruleset intends: every check passes. The
# manifest path is the file path without /files/<digest>, the v1 manifest is
# the same path under /api/v1/datasets, the file and manifest are each read
# twice per Origin value, and only one request sends Authorization. The
# script sends 22 requests, and HAPPY holds one response for each: indices
# 0-15 are the file and manifest variants, 16-17 the v1 manifest, 18 the
# Authorization read, 19 the X-API-Key read, 20 the HEAD and 21 the selector.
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

# 2. A file the edge already holds answers HIT first, which fails.
happy
HAPPY[0]=HIT
run "${HAPPY[@]}"
check "a first HIT exits 1" "$(is "$status" 1)"
check "a first HIT is named" "$(says "got HIT, want MISS")"

# 3. A cross-origin variant never stored fails its HIT.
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

# 4. Every read answers Access-Control-Allow-Origin: *. An echoed origin fails
# for a request with an Origin, and a missing header fails for any request,
# including one with no Origin.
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

# 5. An authenticated read served from cache fails.
happy
HAPPY[18]=HIT
run "${HAPPY[@]}"
check "an authenticated HIT exits 1" "$(is "$status" 1)"
check "an authenticated HIT is named" "$(says "with Authorization: got HIT, want BYPASS DYNAMIC")"

# 5b. A keyed read (X-API-Key) served from cache fails, with the cache status
# named. A refused key (401) that bypasses the cache passes, and one answered
# with another status fails.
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

# 6. A HEAD served from cache fails.
happy
HAPPY[20]=HIT
run "${HAPPY[@]}"
check "a cached HEAD exits 1" "$(is "$status" 1)"
check "a cached HEAD is named" "$(says "HEAD /api/v1/datasets/spec_a/cv_0123: got HIT, want DYNAMIC")"

# 6b. The origin may refuse a HEAD (dfo-apis answers 405); the check reads the
# edge's cache status whatever the origin answered. A GET that answers 405
# still fails.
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

# 6c. The selector answers 200 DYNAMIC with Access-Control-Allow-Origin: *.
# A redirect, a cached answer or a missing CORS header fails.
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

# 7. A response that shows Cache-Tag to the visitor fails.
happy
HAPPY[0]=TAG:MISS
run "${HAPPY[@]}"
check "a visible Cache-Tag exits 1" "$(is "$status" 1)"
check "a visible Cache-Tag is named" "$(says "shows a Cache-Tag header")"

# 8. A failed request fails its check and the later checks still run: the
# failure is the first manifest read, and all 22 requests are sent.
happy
HAPPY[8]=FAIL
run "${HAPPY[@]}"
check "a failed request exits 1" "$(is "$status" 1)"
check "a failed request is named" "$(says "got error, want MISS")"
check "later checks still run" "$(is "$(grep -c '^curl' <<<"$calls")" 22)"

# 9. After a purge, every variant answers MISS: nine reads, four sending
# each Origin value for the file and manifest only.
ARGS=(--after-purge)
run "MISS@*" "MISS@*" "MISS@*" "MISS@*" "MISS@*" "MISS@*" "MISS@*" "MISS@*" "MISS@*"
check "after-purge MISS on every variant exits 0" "$(is "$status" 0)"
check "after-purge sends nine reads" "$(is "$(grep -c '^curl' <<<"$calls")" 9)"
run "MISS@*" "MISS@*" "HIT@*" "MISS@*" "MISS@*" "MISS@*" "MISS@*" "MISS@*" "MISS@*"
check "after-purge HIT exits 1" "$(is "$status" 1)"
check "after-purge HIT is named" "$(says "got HIT, want MISS")"
ARGS=()

# 9b. After a revocation, every variant answers 410 and no HIT or STALE: the
# same nine reads. A 410 that is a MISS or DYNAMIC passes, a 410 served from
# cache fails, and a 200 fails even when it is a MISS.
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

# 10. A usage error exits 2 and sends nothing: a manifest path as file-path,
# then no arguments.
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
