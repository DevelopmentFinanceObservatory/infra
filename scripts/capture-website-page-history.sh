#!/usr/bin/env bash
# Counts the website's daily page views from Cloud Run's request log, for the
# days before the website's own request log, and prints them as JSON lines for
# load-website-page-history.sh. It changes nothing in Google Cloud.
#
# Example: scripts/capture-website-page-history.sh 2026-10-14 2026-10-23 >website-page-history.jsonl
#
# The dates are UTC days, both inclusive. A failed run prints no lines. No URL
# or user agent is written to disk.
#
# Needs gcloud signed in with logging read access to prod-fin-observatory, jq,
# node and npm.
set -euo pipefail
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/web-history-lib.sh
. "$repo_root/scripts/web-history-lib.sh"

project=prod-fin-observatory
# The public domain first reached the service at 2026-10-14 06:21 UTC. Earlier
# entries are the run.app preview host, which the host rule drops.
first_day=2026-10-14

[ $# -eq 2 ] || { echo "usage: capture-website-page-history.sh <start_date> <end_date>" >&2; exit 2; }
start="$1" end="$2"
for tool in jq gcloud node npm; do
    command -v "$tool" >/dev/null || { echo "$tool not found." >&2; exit 1; }
done
wh_check_range "$start" "$end"
[[ ! "$start" < "$first_day" ]] || {
    echo "start date $start is before $first_day, when the public domain first reached the website service" >&2
    exit 2
}
# WEB_HISTORY_TODAY sets today's date, for the tests.
today="${WEB_HISTORY_TODAY:-$(jq -rn 'now | todate[0:10]')}"
yesterday="$(jq -rn --arg d "$today" '$d | strptime("%Y-%m-%d") | mktime - 86400 | todate[0:10]')"
[[ ! "$end" > "$yesterday" ]] || {
    echo "end date $end has not ended in UTC, so its figures are partial; the latest end date today is $yesterday" >&2
    exit 2
}
oldest="$(jq -rn --arg d "$today" '$d | strptime("%Y-%m-%d") | mktime - 29 * 86400 | todate[0:10]')"
[[ ! "$start" < "$oldest" ]] || {
    echo "start date $start is older than $oldest, the oldest day whole in Cloud Logging's _Default bucket, which keeps entries for 30 days; the figures for $start would be partial" >&2
    exit 2
}

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
# Installed from the committed lockfile into a temporary copy, so nothing lands
# in the repository and a registry that hands back other code fails the
# integrity check.
mkdir "$work/isbot"
cp "$repo_root/scripts/website-page-history/package.json" \
    "$repo_root/scripts/website-page-history/package-lock.json" "$work/isbot/"
npm ci --prefix "$work/isbot" --ignore-scripts --no-audit --no-fund --loglevel=error >/dev/null ||
    { echo "npm ci failed, so the isbot pin in scripts/website-page-history/package-lock.json could not be installed" >&2; exit 1; }

rows=()
day="$start"
while [[ ! "$day" > "$end" ]]; do
    next="$(jq -rn --arg d "$day" '$d | strptime("%Y-%m-%d") | mktime + 86400 | todate[0:10]')"
    filter="resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"dfo-prod-website\"
        AND log_id(\"run.googleapis.com/requests\")
        AND httpRequest.status>=200 AND httpRequest.status<300
        AND NOT httpRequest.requestUrl=~\"^https?://[^/]+/_next/\"
        AND timestamp>=\"${day}T00:00:00Z\" AND timestamp<\"${next}T00:00:00Z\""
    if ! row="$(gcloud logging read "$filter" --project="$project" --order=asc \
        --format='value(httpRequest.status,httpRequest.requestUrl,httpRequest.userAgent)' 2>"$work/gcloud.err" |
        node "$repo_root/scripts/website-page-history-classify.mjs" "$work/isbot" "$day")"; then
        echo "reading $day failed:" >&2
        cat "$work/gcloud.err" >&2
        exit 1
    fi
    # gcloud can warn on stderr and still exit 0, as when it stops early.
    if [ -s "$work/gcloud.err" ]; then
        echo "gcloud wrote to stderr reading $day, so the day may be incomplete:" >&2
        cat "$work/gcloud.err" >&2
        exit 1
    fi
    rows+=("$row")
    day="$next"
done

[ "${#rows[@]}" -gt 0 ] || { echo "no days were read" >&2; exit 1; }
printf '%s\n' "${rows[@]}"
