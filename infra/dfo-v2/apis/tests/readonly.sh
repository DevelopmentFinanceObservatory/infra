#!/usr/bin/env bash
# Run after terraform init -backend=false. Only mocked plans are inspected.
set -euo pipefail
cd "$(dirname "$0")/.."
terraform test -test-directory=tests/readonly -var-file=readonly.tfvars -json -verbose |
    jq -n -e --argjson runs '["readonly", "readonly_memo"]' -f tests/readonly/check.jq

# The plan has the same dev grants with every /v2 group on.
terraform test -test-directory=tests/consumers -var-file=readonly.tfvars -var-file=consumers.tfvars -json -verbose |
    jq -n -e --argjson runs '["consumers"]' -f tests/readonly/check.jq

# The drain keeps the overlay, so the plan still has the takedown Job.
terraform test -test-directory=tests/drain -var-file=readonly.tfvars -var-file=consumers.tfvars -var-file=drain.tfvars -json -verbose |
    jq -ne '
      [inputs | select(.type == "test_plan") | .test_plan.resource_changes
       | map(select(.mode == "managed") | {type} + .change.after)
       | all(.[]; .project != "dev-fin-observatory") and
         ([.[] | select(.type == "google_cloud_run_v2_service") |
           .template[0].scaling[0].min_instance_count] == [0,0,0]) and
         any(.[]; .type == "google_cloud_run_v2_job" and .name == "dfo-v2-datasets-takedown") and
         all(.[] | select(.type == "google_cloud_scheduler_job"); .paused)]
      == [true, true]'

# The mock provider fills computed strings with eight random characters, which
# differ between runs, so those are masked.
replay_plan() {
    terraform test -test-directory=tests/readonly -var-file=readonly.tfvars "$@" -json -verbose |
        jq -n '[inputs | select(.type == "test_plan" and ."@testrun" == "readonly") | .test_plan
                | {resource_changes: (.resource_changes | map({key: .address, value: .change}) | from_entries), output_changes}]
               | first
               | walk(if type == "string" then sub("^(?<sa>serviceAccount:)?[a-z0-9]{8}$"; "\(.sa // "")random") else . end)'
}
off="$(mktemp)"
on="$(mktemp)"
trap 'rm -f "$off" "$on"' EXIT
replay_plan >"$off"
replay_plan -var-file=catalogue-schedule.tfvars >"$on"
jq -n -e --slurpfile off "$off" --slurpfile on "$on" '
  ["resource_changes", "google_cloud_scheduler_job.origin_catalogue", "after", "paused"] as $paused
  | ($off[0] | getpath($paused)) == true and $on[0] == ($off[0] | setpath($paused; false))'

# readonly_override.tf replaces the service's minimum, so a chosen one must pass.
# The render budget must reach the API and no other container.
replay_plan -var=apis_min_instances=2 -var=apis_max_instances=10 \
    -var=apis_max_request_concurrency=8 -var=datasets_materialise_budget_bytes=1048576000 |
    jq -e '([.resource_changes[] | .after | select(.name? == "dfo-v2-apis" and .template?[0].scaling?)
            | .template[0].scaling[0].min_instance_count, .scaling[0].max_instance_count,
              .template[0].max_instance_request_concurrency] == [2, 10, 8])
           and ([.resource_changes[].after | .name? as $name | .. | objects
                 | select(.name? == "DATASETS_MATERIALISE_BUDGET_BYTES") | [$name, .value]]
                == [["dfo-v2-apis", "1048576000"]])'
