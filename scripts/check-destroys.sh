#!/usr/bin/env bash
# Fails when a saved Terraform plan would delete or replace a protected
# resource. Those are the types whose loss is hard to recover from, and the
# network and DNS types, whose protection here stands in for `prevent_destroy`
# in the consumer-psc-network module. A replace also shows as a "delete" action.
# Other types pass, since the dcp stack replaces a null_resource on every run.
# Add new data-bearing types to the list below.
#
# The caller decides what an "allow-destroy" override means.
#
# Usage: check-destroys.sh <planfile>   # run from the stack's terraform dir
# Exit:  0 = safe, 3 = protected destroy(s) found, other = error.
set -euo pipefail

plan="${1:?usage: check-destroys.sh <planfile>}"
protected='^google_(spanner_instance|spanner_database|sql_database_instance|sql_database|storage_bucket|bigquery_dataset|bigquery_reservation|secret_manager_secret|compute_network|compute_subnetwork|compute_address|dns_managed_zone|dns_record_set)$'

# To a file, since the setup-terraform wrapper can put its own lines into a
# piped stdout. The file has every value of the plan in plain text, so the trap
# removes it.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
terraform show -json "$plan" >"$work/plan.json"

# A plan for a stack with no resources has no resource_changes key at all.
destroys="$(jq -r --arg re "$protected" '
  (.resource_changes // [])[]
  | select(.change.actions | index("delete"))
  | select(.type | test($re))
  | "  \(.change.actions | join("+"))\t\(.address)\t(\(.action_reason // "n/a"))"
' "$work/plan.json")"

if [ -n "$destroys" ]; then
  echo "Protected-resource destroys/replacements in this plan:"
  echo "$destroys"
  exit 3
fi

echo "No protected-resource destroys in this plan."
