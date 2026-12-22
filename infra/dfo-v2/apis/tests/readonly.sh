#!/usr/bin/env bash
# Run after terraform init -backend=false. Only mocked plans are inspected.
set -euo pipefail
cd "$(dirname "$0")/.."
terraform test -test-directory=tests/readonly -var-file=readonly.tfvars -json -verbose |
    jq -n -e -f tests/readonly/check.jq

terraform test -test-directory=tests/drain -var-file=readonly.tfvars -var-file=drain.tfvars -json -verbose |
    jq -ne '
      [inputs | select(.type == "test_plan") | .test_plan.resource_changes
       | map(select(.mode == "managed") | {type} + .change.after)
       | all(.[]; .project != "dev-fin-observatory") and
         ([.[] | select(.type == "google_cloud_run_v2_service") |
           .template[0].scaling[0].min_instance_count] == [0,0,0]) and
         all(.[] | select(.type == "google_cloud_scheduler_job"); .paused)]
      == [true, true]'

# catalogue-schedule.tfvars unpauses the origin catalogue schedule and changes
# nothing else in the replay plan. The mock provider fills computed strings
# with eight random characters, which differ between runs, so those are masked.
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
