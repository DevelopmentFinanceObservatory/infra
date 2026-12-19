#!/usr/bin/env bash
# Run after terraform init -backend=false. Checks the mocked plan of
# tests/v2.tftest.hcl for what the module's outputs do not expose: the
# root grants nothing to allUsers or allAuthenticatedUsers, the service
# scales to zero, its network sits in the v2 block, and none of the
# resources this root leaves out are planned. No planned value names a dev
# or production resource, and the deployer's one registry grant is writer on
# this root's dfo-website. Extra arguments go to terraform test, for a
# negative control.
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
          $t.scaling[0].max_instance_count == 5,
          $t.containers[0].resources[0].limits == {"cpu": "1", "memory": "2Gi"},
          ($rc | map(select(.type == "google_compute_subnetwork")) | .[0].change.after.ip_cidr_range) == "10.101.1.0/24",
          ($rc | map(select(.type | endswith("_iam_member") or endswith("_iam_binding"))
                     | select(.change.after.member == "allUsers" or .change.after.member == "allAuthenticatedUsers"
                              or ((.change.after.members // []) | any(. == "allUsers" or . == "allAuthenticatedUsers"))))
           | length) == 0,
          ($rc | map(select(.type == "google_cloud_scheduler_job" or .type == "google_monitoring_alert_policy"
                            or .type == "google_monitoring_uptime_check_config" or .type == "google_logging_metric"
                            or .type == "google_secret_manager_secret" and .change.after.secret_id == "dfo-v2-token-signing-key"))
           | length) == 0,
          ($addresses | map(select(startswith("module.docs_publisher"))) | length) == 0,
          ($rc | map(select(.type == "google_cloud_run_v2_job")) | map(.change.after.name) | sort)
            == ["dfo-v2-website-migrate"],
          # The switch set follows the mounts of the API overlay (env.auto.tfvars).
          ([$t.containers[0].env[] | select(.name | test("^V2_.*_ENABLED$")) | select(.value == "true") | .name] | sort)
            == ["V2_SEARCH_ENABLED", "V2_STUDIO_SEED_ENABLED", "V2_VERSIONS_ENABLED"],
          ($rc | map(.change.after) | tostring | test("dfo-dev|dfo-prod|dev-fin|prod-fin") | not),
          ($rc | map(select(.type | startswith("google_artifact_registry_repository_iam")))
           | map({type, repository: .change.after.repository, role: .change.after.role}))
            == [{type: "google_artifact_registry_repository_iam_member", repository: "dfo-website", role: "roles/artifactregistry.writer"}]
        ] | all'
