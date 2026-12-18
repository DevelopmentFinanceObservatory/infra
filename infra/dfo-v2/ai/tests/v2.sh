#!/usr/bin/env bash
# Run after terraform init -backend=false. Checks the mocked plan of
# tests/v2.tftest.hcl for what the module's outputs do not expose: the
# service is private, scales to zero, egresses onto the API root's network,
# and mounts no Langfuse setting; and the root builds no network of its own.
set -euo pipefail
cd "$(dirname "$0")/.."
terraform test -json -verbose "$@" |
    jq -n -e '
      [inputs | select(.type == "test_plan") | .test_plan.resource_changes
       | map(select(.mode == "managed"))] | first as $rc
      | ($rc | map(select(.type == "google_cloud_run_v2_service")) | .[0].change.after.template[0]) as $t
      | ($rc | map(.address)) as $addresses
      | [
          ($rc | map(select(.type == "google_cloud_run_v2_service")) | length) == 1,
          $t.scaling[0].min_instance_count == 0,
          $t.scaling[0].max_instance_count == 2,
          $t.containers[0].resources[0].limits == {"cpu": "2", "memory": "2Gi"},
          $t.vpc_access[0].network_interfaces[0].network == "projects/v2-fin-observatory/global/networks/dfo-v2-apis-psc",
          ([$t.containers[0].env[].name | select(startswith("LANGFUSE"))] | length) == 0,
          ($addresses | map(select(endswith(".public") or startswith("module.psc_network"))) | length) == 0,
          ($rc | map(select(.type | startswith("google_compute") or startswith("google_dns"))) | length) == 0
        ] | all'
