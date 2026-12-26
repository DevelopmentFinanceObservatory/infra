#!/usr/bin/env bash
# Run after terraform init -backend=false. Checks the mocked plan of
# tests/v2.tftest.hcl for what the module's outputs do not expose. The
# service is public as the stack sets it, the root's one public grant being
# allUsers as run.invoker on the ai service. It scales to zero, egresses onto
# the API root's network and mounts no Langfuse setting. The root builds no
# network of its own, creates the four harness maintenance Jobs, imports
# nothing and schedules nothing. It mounts dev's Jev secret and grants the
# runtime account that one. No other planned value names a dev or production
# resource, and the deployer's one registry grant is writer on this root's
# dfo-ai. Each V2_* switch that is on needs API settings, listed in NEEDS
# below, and ../apis/consumers.tfvars must turn those on. Extra arguments go to terraform test, for a negative control.
set -euo pipefail
cd "$(dirname "$0")/.."
plan="$(mktemp)"
trap 'rm -f "$plan"' EXIT
terraform test -json -verbose "$@" >"$plan"
jq -n -e --arg jev projects/dev-fin-observatory/secrets/dfo-dev-ai-typesafe-api-key '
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
          ([$t.containers[0].env[] | select(.name == "DFO_JEV_API_KEY") | .value_source[0].secret_key_ref[0].secret]) == [$jev],
          ($rc | map(select(.type == "google_secret_manager_secret_iam_member" and .change.after.secret_id == $jev) | .change.after.role))
            == ["roles/secretmanager.secretAccessor"],
          ([$t.containers[0].env[] | select(.name | startswith("V2_")) | {name, value}] | sort_by(.name))
            == [{name: "V2_COMPONENTS_ENABLED", value: "true"}, {name: "V2_GRAPH_ENABLED", value: "true"},
                {name: "V2_PRESENTATION_ENABLED", value: "true"}],
          ($rc | map(select(.type | endswith("_iam_member") or endswith("_iam_binding"))
                     | select(.change.after.member == "allUsers" or .change.after.member == "allAuthenticatedUsers"
                              or ((.change.after.members // []) | any(. == "allUsers" or . == "allAuthenticatedUsers"))))
           | map({type, name: .change.after.name, role: .change.after.role, member: .change.after.member}))
            == [{type: "google_cloud_run_v2_service_iam_member", name: "dfo-v2-ai", role: "roles/run.invoker", member: "allUsers"}],
          ($addresses | map(select(startswith("module.psc_network"))) | length) == 0,
          ($rc | map(select(.type | startswith("google_compute") or startswith("google_dns"))) | length) == 0,
          ($rc | map(select(.type == "google_cloud_run_v2_job")) | map(.change.after.name) | sort)
            == ["dfo-v2-ai-cited-frames-export", "dfo-v2-ai-conversion-restore", "dfo-v2-ai-plan-rewrite", "dfo-v2-ai-price-key-rewrite"],
          ($rc | map(select(.change.importing != null)) | length) == 0,
          ($rc | map(select(.type == "google_cloud_scheduler_job")) | length) == 0,
          ($rc | map(.change.after) | tostring | split($jev) | join("") | test("dfo-dev|dfo-prod|dev-fin|prod-fin") | not),
          ($rc | map(select(.type | startswith("google_artifact_registry_repository_iam")))
           | map({type, repository: .change.after.repository, role: .change.after.role}))
            == [{type: "google_artifact_registry_repository_iam_member", repository: "dfo-ai", role: "roles/artifactregistry.writer"}]
        ] | all' <"$plan"

# <harness switch> <the API setting it needs and its value>. The service mount
# serves the Presentation catalogue.
NEEDS='V2_GRAPH_ENABLED DFO_V2_MOUNT_GRAPH true
V2_PRESENTATION_ENABLED DFO_V2_MOUNT_SERVICE true
V2_COMPONENTS_ENABLED DFO_V2_MOUNT_COMPONENTS true
V2_COMPONENTS_ENABLED DFO_V2_COMPONENT_WRITES true'
on="$(jq -n -r '
  [inputs | select(.type == "test_plan") | .test_plan.resource_changes[]
   | select(.mode == "managed" and .type == "google_cloud_run_v2_service")] | first
  | .change.after.template[0].containers[0].env[] | select(.name | startswith("V2_")) | select(.value == "true") | .name' <"$plan")"
checked=0
while read -r switch setting value; do
    grep -qxF "$switch" <<<"$on" || continue
    checked=$((checked + 1))
    grep -qE "^ *$setting *= *\"$value\"" ../apis/consumers.tfvars || {
        echo "FAIL: $switch is on and ../apis/consumers.tfvars does not set $setting to $value" >&2
        exit 1
    }
done <<<"$NEEDS"
echo "harness switches: checked $checked API settings"
[ "$checked" -gt 0 ] || { echo "FAIL: no harness switch was checked against the API overlay" >&2; exit 1; }
