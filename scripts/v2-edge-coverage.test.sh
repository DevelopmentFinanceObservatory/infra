#!/usr/bin/env bash
# Checks the deployed path expressions in an isolated Terraform directory with
# no provider, backend, or infrastructure resources.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EDGE="$ROOT/infra/stacks/edge/cloudflare_rules.tf"
LOGS="$ROOT/infra/stacks/edge-logs/cloudflare_logpush.tf"
ALERT="$ROOT/infra/stacks/apis/search_alert.tf"

metric="$(sed -n '/^resource "google_logging_metric" "search_resolve_5xx" {$/,/^}/p' "$ALERT")"
pattern="$(sed -n 's/^[[:space:]]*httpRequest\.requestUrl=~"\(.*\)"$/\1/p' <<<"$metric")"
[ -n "$pattern" ]
jq -ne --arg pattern "$pattern" '
    ["https://apis.test/api/search/resolve", "https://apis.test/v2/search/resolve?x=1",
     "/v2/search/resolve", "https://apis.test/internal/search/restore?part=2"] | all(test($pattern))'
jq -ne --arg pattern "$pattern" '
    ["https://apis.test/v2/search/resolve-more", "https://apis.test/else?url=/v2/search/resolve",
     "https://apis.test/api/legacy-search/search/resolve", "https://apis.test/v2/search/options",
     "/internal/search/restore/extra", "/api/search/restore"]
    | all(test($pattern) | not)'
grep -Fq 'httpRequest.requestMethod="POST"' <<<"$metric"
grep -Fq 'httpRequest.status>=500' <<<"$metric"

if ! command -v terraform >/dev/null; then
    echo "skip Terraform expression tests: terraform not on PATH"
    exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export CHECKPOINT_DISABLE=1
expression="$(awk '/ref += "api_per_ip"/{active=1} active && /expression += / {sub(/^[ ]*expression += /, ""); print; exit}' "$EDGE")"
[ -n "$expression" ]
{
    # Read the first locals block, which defines the rate-limit expressions.
    awk '/^locals \{/{active=1} active {print; if (/^}/) exit}' "$EDGE"
    sed -n '/^locals {$/,/^}/p' "$LOGS"
    cat <<'HCL'
variable "domain" { default = "site.test" }
variable "edge_v2_rate_limit_enabled" { type = bool }
variable "edge_logpush_bucket" { default = "not-a-real-bucket" }
locals {
  preview_host = "preview.site.test"
  mcp_host = "mcp.site.test"
  api_host = null
  api_services_host = null
}
HCL
} >"$WORK/main.tf"

expr="jsonencode({limit = $expression, log = jsondecode(local.edge_logpush_filter)})"
render() {
    terraform -chdir="$WORK" console -var="edge_v2_rate_limit_enabled=$1" <<<"$expr" | jq -r 'fromjson'
}
on="$(render true)"
off="$(render false)"
jq -e '.limit | contains("\"/api/v1/\"") and contains("\"/api/legacy-search/\"") and
    contains("eq \"/v2\"") and contains("\"/v2/\"") and contains("\"/v2/mcp/\"")' <<<"$on"
jq -e '.limit | contains("\"/api/legacy-search/\"") and (contains("\"/v2/\"") | not)' <<<"$off"
jq -e '.log.where.and | .[0] == {key:"ClientRequestMethod",operator:"eq",value:"GET"} and
    (.[1].or | all(.key == "ClientRequestPath" and .operator == "startsWith")) and
    (.[1].or | map(.value) | sort) == ["/api/datasets/", "/api/legacy-search/datasets/", "/api/v1/datasets/", "/v2/datasets/"]' <<<"$on"
grep -Eq '^edge_v2_rate_limit_enabled[[:space:]]*=[[:space:]]*true$' "$ROOT/infra/dfo-prod/edge/env.auto.tfvars"
echo "Search alert, shared edge limit, and Logpush cover current and historical paths"
