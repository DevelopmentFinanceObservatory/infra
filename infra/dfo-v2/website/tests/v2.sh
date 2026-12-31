#!/usr/bin/env bash
# Run after terraform init -backend=false. Checks the mocked plan of
# tests/v2.tftest.hcl for what the module's outputs do not expose: the
# root grants nothing to allUsers or allAuthenticatedUsers, the service
# scales to zero, its network sits in the v2 block, and none of the
# resources this root leaves out are planned. No planned value names a dev
# or production resource, and the deployer's one registry grant is writer on
# this root's dfo-website.
#
# The site's pages post to its /v2 gateway, which forwards the browser's
# Origin, and the API refuses a /v2 POST from an Origin its DFO_CORS_ORIGINS
# does not list. So ../apis/consumers.tfvars, the overlay this website runs
# against, must list the service's own origin (BETTER_AUTH_URL).
#
# The website's runtime account owns its accessor grant on the token signing
# key and its invoker grant on the API here, one of each.
#
# Extra arguments go to terraform test, for a negative control.
set -euo pipefail
cd "$(dirname "$0")/.."
plan="$(mktemp)"
trap 'rm -f "$plan"' EXIT
terraform test -json -verbose "$@" >"$plan"
jq -n -e '
      [inputs | select(.type == "test_plan") | .test_plan.resource_changes
       | map(select(.mode == "managed"))] | first as $rc
      | ($rc | map(select(.type == "google_cloud_run_v2_service")) | .[0].change.after.template[0]) as $t
      | ($rc | map(.address)) as $addresses
      | "dfo-v2-website-run@v2-fin-observatory.iam.gserviceaccount.com" as $runtime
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
          # The Library share check Job calls the API as the website account and mounts no secret.
          ($rc | map(select(.address == "google_cloud_run_v2_job.website_library_share_check")
                     | .change.after.template[0].template[0]
                     | {account: .service_account, command: .containers[0].command,
                        env: (.containers[0].env | map(.name) | sort),
                        secrets: (.containers[0].env | map(select(.value == null)
                                  | [.name, .value_source[0].secret_key_ref[0].secret, .value_source[0].secret_key_ref[0].version]))}))
            == [{account: $runtime, command: ["node"],
                 secrets: [],
                 env: ["SEARCH_API_BASE", "WEBSITE_DB_HOST", "WEBSITE_DB_INSTANCE_CONNECTION_NAME", "WEBSITE_DB_NAME", "WEBSITE_DB_USER"]}],
          # Every storage grant this root plans: the runtime account reads the
          # docs corpus and creates objects under one prefix of one bucket.
          ($rc | map(select(.type | test("^google_storage_.*(iam|acl|access_control)"))
                     | {type, member: .change.after.member, bucket: .change.after.bucket, role: .change.after.role,
                        condition: (.change.after.condition | map(.expression))}) | sort_by(.bucket))
            == [{type: "google_storage_bucket_iam_member", member: "serviceAccount:\($runtime)",
                 bucket: "dfo-v2-docs-corpus-v2-fin-observatory", role: "roles/storage.objectViewer", condition: []},
                {type: "google_storage_bucket_iam_member", member: "serviceAccount:\($runtime)",
                 bucket: "v2-fin-observatory-datasets-working", role: "roles/storage.objectCreator",
                 condition: ["resource.name.startsWith(\"projects/_/buckets/v2-fin-observatory-datasets-working/objects/website-identity-references/\")"]}],
          # Its project roles, which would reach every bucket: Cloud SQL alone.
          # The custom login role has no id until apply.
          ($rc | map(select((.type | startswith("google_project_iam_")) and .change.after.member == "serviceAccount:\($runtime)")
                     | .change.after.role // "unknown") | sort) == ["roles/cloudsql.client", "unknown"],
          ($rc | map(select(.type == "google_cloud_run_v2_job")) | map(.change.after.name) | sort)
            == ["dfo-v2-website-library-share-check", "dfo-v2-website-migrate"],
          ($rc | map(select(.type == "google_secret_manager_secret_iam_member" and .change.after.secret_id == "dfo-v2-token-signing-key"))
           | map(.change.after.role)) == ["roles/secretmanager.secretAccessor"],
          ($rc | map(select(.type == "google_cloud_run_v2_service_iam_member" and .change.after.name == "dfo-v2-apis"))
           | map(.change.after.role)) == ["roles/run.invoker"],
          ($rc | map(.change.after) | tostring | test("dfo-dev|dfo-prod|dev-fin|prod-fin") | not),
          ($rc | map(select(.type | startswith("google_artifact_registry_repository_iam")))
           | map({type, repository: .change.after.repository, role: .change.after.role}))
            == [{type: "google_artifact_registry_repository_iam_member", repository: "dfo-website", role: "roles/artifactregistry.writer"}]
        ] | all' <"$plan"

origin=$(jq -n -r '
  [inputs | select(.type == "test_plan") | .test_plan.resource_changes[]
   | select(.mode == "managed" and .type == "google_cloud_run_v2_service")] | first
  | [.change.after.template[0].containers[0].env[] | select(.name == "BETTER_AUTH_URL") | .value] | first // ""' <"$plan")
[ -n "$origin" ] || { echo "FAIL: the planned service sets no BETTER_AUTH_URL" >&2; exit 1; }
list="$(sed -n 's/^dfo_cors_origins *= *"\(.*\)"$/\1/p' ../apis/consumers.tfvars)"
[ -n "$list" ] || { echo "FAIL: ../apis/consumers.tfvars sets no dfo_cors_origins" >&2; exit 1; }
tr ',' '\n' <<<"$list" | sed 's/^ *//; s/ *$//' | grep -qxF "$origin" || {
    echo "FAIL: ../apis/consumers.tfvars dfo_cors_origins does not list $origin" >&2
    exit 1
}
