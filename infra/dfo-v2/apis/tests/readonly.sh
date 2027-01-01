#!/usr/bin/env bash
# Run after terraform init -backend=false. Only mocked plans are inspected.
set -euo pipefail
cd "$(dirname "$0")/.."
terraform test -test-directory=tests/readonly -var-file=readonly.tfvars -json -verbose |
    jq -n -e --argjson runs '["readonly", "readonly_memo"]' -f tests/readonly/check.jq

# With every /v2 group and component writes on, the plan holds the same dev
# grants, all read-only, and names no other dev resource.
terraform test -test-directory=tests/consumers -var-file=readonly.tfvars -var-file=consumers.tfvars -json -verbose |
    jq -n -e --argjson runs '["consumers"]' -f tests/readonly/check.jq

# The load test overlay adds one read-only dev grant, for the origin catalogue
# job to read the mixer's revision, and changes the API's three settings.
load_test="$(mktemp)"
off="$(mktemp)"
on="$(mktemp)"
trap 'rm -f "$load_test" "$off" "$on"' EXIT
terraform test -test-directory=tests/loadtest -var-file=readonly.tfvars -var-file=consumers.tfvars -var-file=load-test.tfvars -json -verbose >"$load_test"
jq -n -e --argjson runs '["load_test", "publish_documents_first"]' -f tests/readonly/check.jq "$load_test"
jq -n -e '
  [inputs | select(.type == "test_plan")
   | {run: ."@testrun"} + (.test_plan.resource_changes[]
     | select(.type == "google_cloud_run_v2_service" and .change.after.name == "dfo-v2-apis")
     | .change.after.template[0]
     | {concurrency: .max_instance_request_concurrency, cpu_idle: .containers[0].resources[0].cpu_idle,
        startup: (.containers[0].startup_probe[0].http_get[0].path // null),
        warm: ([.containers[0].env[] | select(.name == "DFO_WARM_BEFORE_READY") | .value] | first)})]
  | sort_by(.run)
  == [{run: "load_test", concurrency: 250, cpu_idle: false, startup: "/readyz", warm: "true"},
      {run: "publish_documents_first", concurrency: 250, cpu_idle: false, startup: null, warm: null}]' "$load_test"

# The drain keeps the overlay, so the plan still holds the takedown Job.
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
replay_plan >"$off"
replay_plan -var-file=catalogue-schedule.tfvars >"$on"
jq -n -e --slurpfile off "$off" --slurpfile on "$on" '
  ["resource_changes", "google_cloud_scheduler_job.origin_catalogue", "after", "paused"] as $paused
  | ($off[0] | getpath($paused)) == true and $on[0] == ($off[0] | setpath($paused; false))'
