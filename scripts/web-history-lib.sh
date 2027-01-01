# shellcheck shell=bash
# Sourced by the load-*-history.sh loaders and capture-website-page-history.sh,
# after they set repo_root.
#
# The loaders' calls run as the web_history_service_account output of
# infra/dfo-prod/telemetry, so the caller needs
# roles/iam.serviceAccountTokenCreator on that account, and the account needs
# read access in GA4 and Search Console (that README's "Web history before the
# exports"). BigQuery is driven over its REST API, since bq has no impersonation
# flag.

# shellcheck disable=SC2154 # set by the sourcing loader
wh_telemetry_root="${repo_root:?set repo_root before sourcing web-history-lib.sh}/infra/dfo-prod/telemetry"
# Search Console allows at most 25000 rows per request. Tests set a small page
# to exercise paging.
wh_page_size="${WEB_HISTORY_PAGE_SIZE:-25000}"
wh_bigquery="https://bigquery.googleapis.com/bigquery/v2"

wh_require_tools() {
    local tool
    for tool in curl jq gcloud terraform; do
        command -v "$tool" >/dev/null || { echo "$tool not found." >&2; exit 1; }
    done
}

wh_check_range() {
    local day
    for day in "$1" "$2"; do
        if ! [[ "$day" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] ||
            [ "$(jq -rn --arg d "$day" '$d | strptime("%Y-%m-%d") | mktime | todate[0:10]' 2>/dev/null)" != "$day" ]; then
            echo "not a YYYY-MM-DD date: $day" >&2
            exit 2
        fi
    done
    [[ ! "$1" > "$2" ]] || { echo "start date $1 is after end date $2" >&2; exit 2; }
}

# The GA4 and Search Console APIs finish a day's figures about 2 to 3 days late,
# and the fourth day covers Search Console's Pacific Time days. A run replaces
# its whole range, so an unfinished day would load as partial or empty and clear
# what the table had for it.
wh_check_dates() {
    local latest
    wh_check_range "$1" "$2"
    latest="$(jq -rn 'now - 4 * 86400 | todate[0:10]')"
    [[ ! "$2" > "$latest" ]] || {
        echo "end date $2 is less than 4 days old, so the APIs may not have finished it; the latest end date today is $latest" >&2
        exit 2
    }
}

# For sources whose figures are final once the UTC day ends. A run replaces its
# whole range, and today's figures are still partial.
wh_check_ended() {
    local yesterday
    wh_check_range "$1" "$2"
    yesterday="$(jq -rn 'now - 86400 | todate[0:10]')"
    [[ ! "$2" > "$yesterday" ]] || {
        echo "end date $2 has not ended in UTC, so its figures are partial; the latest end date today is $yesterday" >&2
        exit 2
    }
}

# wh_read_rows <file> <start> <end> <path fields> <count fields>: prints the
# file's checked rows, sorted and cut to those fields. Both lists are
# space-separated names, and the path fields may be empty.
wh_read_rows() {
    local rows
    # A problem comes out on stdout with an "error: " prefix, so one jq run
    # both checks and normalises.
    rows="$(jq -rs --arg s "$2" --arg e "$3" --arg p "$4" --arg c "$5" '
        ($p | split(" ") | map(select(. != ""))) as $paths
        | ($c | split(" ") | map(select(. != ""))) as $counts
        | (["date"] + $paths) as $keys
        | def count: type == "number" and . == floor and . >= 0;
        def path: type == "string" and startswith("/");
        def real_day: type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$")
            and (strptime("%Y-%m-%d") | mktime | todate[0:10]) == .;
        def bad: type != "object" or (.date | real_day | not)
            or any(.[$paths[]]; path | not) or any(.[$counts[]]; count | not);
        def key: [.[$keys[]]];
        if length == 0 then "error: the file holds no rows"
        elif any(.[]; bad) then "error: rows without a YYYY-MM-DD date\($paths | map(", a \(.) starting with /") | join("")) and whole, non-negative \($counts | join(" and ")):\n\(map(select(bad) | tojson) | join("\n"))"
        elif any(.[]; .date < $s or .date > $e) then "error: dates outside \($s) to \($e):\n\(map(.date | select(. < $s or . > $e)) | join("\n"))"
        elif (map(key) | unique | length) < length then "error: \($keys | map(. + "s") | join(" and ")) on more than one row:\n\(map(key) | group_by(.) | map(select(length > 1) | .[0] | join(" ")) | join("\n"))"
        else sort_by(key)[] | . as $row | reduce ($keys + $counts)[] as $f ({}; .[$f] = $row[$f]) | tojson
        end' "$1")" || { echo "$1 is not JSON lines" >&2; exit 2; }
    [[ "$rows" != error:* ]] || { printf '%s\n' "${rows#error: }" >&2; exit 2; }
    printf '%s\n' "$rows"
}

# `output -raw` on an unapplied stack exits 0 with a warning on stdout, so this
# reads -json.
wh_output() {
    local value
    value="$(cd "$wh_telemetry_root" && terraform output -json "$1" 2>/dev/null </dev/null |
        jq -r 'select(. != null)')" || true
    [ -n "$value" ] || {
        echo "Terraform output $1 not found in infra/dfo-prod/telemetry; apply the telemetry stack first." >&2
        exit 1
    }
    printf '%s\n' "$value"
}

# wh_init [<api scope>]: mints one token for BigQuery and the API, if one is
# named.
wh_init() {
    wh_require_tools
    local dataset_ref
    wh_service_account="$(wh_output web_history_service_account)"
    dataset_ref="$(wh_output web_history_dataset)"
    wh_location="$(wh_output web_history_location)"
    wh_project="${dataset_ref%%.*}"
    wh_dataset="${dataset_ref#*.}"
    wh_token="$(gcloud auth print-access-token \
        --impersonate-service-account="$wh_service_account" \
        --scopes="${1:+$1,}https://www.googleapis.com/auth/bigquery")" || {
        echo "could not mint a token as $wh_service_account" >&2
        exit 1
    }
    wh_work="$(mktemp -d)"
    trap 'rm -rf "$wh_work"' EXIT
    # curl reads the token from this file, so it stays out of the process list.
    (umask 077 && printf 'Authorization: Bearer %s\n' "$wh_token" >"$wh_work/auth")
    : >"$wh_work/create.sql"
    : >"$wh_work/tables"
}

# wh_call <method> <url> [<body file> [<content type>]]
wh_call() {
    local code args=(-sS -X "$1" -H "@$wh_work/auth" -o "$wh_work/response" -w '%{http_code}')
    [ $# -lt 3 ] || args+=(-H "Content-Type: ${4:-application/json}" --data-binary "@$3")
    code="$(curl "${args[@]}" "$2")" || { echo "request failed: $1 $2" >&2; return 1; }
    case "$code" in
    2??) cat "$wh_work/response" ;;
    *)
        echo "$1 $2 answered HTTP $code:" >&2
        cat "$wh_work/response" >&2
        echo >&2
        return 1
        ;;
    esac
}

# wh_pages <url> <request json> <offset field> <limit field>
wh_pages() {
    local offset=0 page count
    while :; do
        jq --arg of "$3" --arg lf "$4" --argjson o "$offset" --argjson l "$wh_page_size" \
            '.[$of] = $o | .[$lf] = $l' <<<"$2" >"$wh_work/request"
        page="$(wh_call POST "$1" "$wh_work/request")"
        count="$(jq '.rows // [] | length' <<<"$page")"
        jq -c '.rows // [] | .[]' <<<"$page"
        [ "$count" -ge "$wh_page_size" ] || break
        offset=$((offset + count))
    done
}

wh_wait() {
    local job="$1" id location
    id="$(jq -r '.jobReference.jobId' <<<"$job")"
    location="$(jq -r '.jobReference.location' <<<"$job")"
    until [ "$(jq -r '.status.state' <<<"$job")" = DONE ]; do
        sleep 2
        job="$(wh_call GET "$wh_bigquery/projects/$wh_project/jobs/$id?location=$location")"
    done
    if jq -e '.status.errorResult' <<<"$job" >/dev/null; then
        echo "BigQuery job $id failed:" >&2
        jq '.status.errors // .status.errorResult' <<<"$job" >&2
        return 1
    fi
}

# wh_stage <table> <schema json> <rows file>: loads the rows into
# _staging_<table> for wh_replace. A table with no rows gets no staging table,
# and wh_replace only clears its range. <schema json> is a BigQuery fields
# array.
wh_stage() {
    local table="$1" schema="$2" rows="$3" boundary="web_history_boundary" config job
    jq -rn --arg t "$wh_project.$wh_dataset.$table" --argjson fields "$schema" '
        "CREATE TABLE IF NOT EXISTS `\($t)` (" + ($fields | map(
            "\(.name) \(.type)\(if .mode == "REQUIRED" then " NOT NULL" else "" end) OPTIONS(description = \(.description | @json))"
        ) | join(", ")) + ") PARTITION BY date;"' >>"$wh_work/create.sql"
    if [ ! -s "$rows" ]; then
        printf '%s empty\n' "$table" >>"$wh_work/tables"
        return
    fi
    config="$(jq -nc --arg p "$wh_project" --arg l "$wh_location" --arg d "$wh_dataset" --arg t "_staging_$table" --argjson fields "$schema" '{
        jobReference: {projectId: $p, location: $l},
        configuration: {load: {
            destinationTable: {projectId: $p, datasetId: $d, tableId: $t},
            schema: {fields: $fields},
            sourceFormat: "NEWLINE_DELIMITED_JSON",
            writeDisposition: "WRITE_TRUNCATE",
            createDisposition: "CREATE_IF_NEEDED"
        }}
    }')"
    {
        printf -- '--%s\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n%s\r\n' "$boundary" "$config"
        printf -- '--%s\r\nContent-Type: application/octet-stream\r\n\r\n' "$boundary"
        cat "$rows"
        printf -- '\r\n--%s--\r\n' "$boundary"
    } >"$wh_work/upload"
    job="$(wh_call POST "https://bigquery.googleapis.com/upload/bigquery/v2/projects/$wh_project/jobs?uploadType=multipart" \
        "$wh_work/upload" "multipart/related; boundary=$boundary")"
    wh_wait "$job"
    printf '%s staged\n' "$table" >>"$wh_work/tables"
}

# DDL cannot run inside a transaction, so each CREATE runs before it. The dates
# are checked YYYY-MM-DD days, so they go into the script as literals.
wh_replace() {
    local range="date BETWEEN DATE '$1' AND DATE '$2'" ref="$wh_project.$wh_dataset" table state query job
    query="$(cat "$wh_work/create.sql")
BEGIN TRANSACTION;"
    while read -r table state; do
        query="$query
DELETE FROM \`$ref.$table\` WHERE $range;"
        [ "$state" = staged ] || continue
        query="$query
INSERT INTO \`$ref.$table\` SELECT * FROM \`$ref._staging_$table\` WHERE $range;"
    done <"$wh_work/tables"
    query="$query
COMMIT TRANSACTION;"
    while read -r table state; do
        [ "$state" = staged ] || continue
        query="$query
DROP TABLE \`$ref._staging_$table\`;"
    done <"$wh_work/tables"
    job="$(jq -n --arg p "$wh_project" --arg l "$wh_location" --arg q "$query" '{
        jobReference: {projectId: $p, location: $l},
        configuration: {query: {query: $q, useLegacySql: false}}
    }')"
    printf '%s\n' "$job" >"$wh_work/request"
    job="$(wh_call POST "$wh_bigquery/projects/$wh_project/jobs" "$wh_work/request")"
    wh_wait "$job"
}

# wh_print_days <start> <end> <label> <rows file> <label> <rows file>
wh_print_days() {
    jq -rn --arg s "$1" --arg e "$2" --arg la "$3" --arg lb "$5" \
        --slurpfile a "$4" --slurpfile b "$6" '
        def per_day(rows): reduce rows[] as $r ({}; .[$r.date] += 1);
        def day: strptime("%Y-%m-%d") | mktime;
        per_day($a) as $ca | per_day($b) as $cb
        | ["date", $la, $lb],
          (range($s | day; ($e | day) + 1; 86400) | todate[0:10] | [., ($ca[.] // 0), ($cb[.] // 0)])
        | @tsv'
}
