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
      == [true]'
