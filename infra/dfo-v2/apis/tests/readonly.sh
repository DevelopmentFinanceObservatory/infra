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
      == [true]'
