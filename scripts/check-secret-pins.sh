#!/usr/bin/env bash
# Fails when a saved Terraform plan mounts a secret version that is missing,
# disabled or destroyed. Terraform checks only the format of a pinned version,
# so such a pin passes plan, then stops the apply's revision from starting, and
# every later image deploy fails with it.
#
# It reads each version's metadata, which needs secretmanager.versions.get (in
# roles/viewer), and never a payload. A Terraform data source would write the
# payload to state.
#
# `latest` and a version unknown at plan are skipped. Version 1 that does not
# exist yet passes when this plan creates the secret, or creates a version of a
# secret that is in state but has none, as after a first apply that failed
# between the two creates. The apply writes that version before the revision
# that mounts it (see the stack's readiness_dependencies).
#
# Each REQUIRED_ENV name must turn up as a known numeric pin. Otherwise the
# check would pass silently if the plan's shape changed or a pin moved back to
# `latest`.
#
# Usage: check-secret-pins.sh <planfile> <default-project> [REQUIRED_ENV...]
#   run from the stack's terraform dir. <default-project> is used only when a
#   planned resource names no project.
# Exit:  0 = every pinned version is ENABLED and every REQUIRED_ENV is pinned,
#        3 = a version is not ENABLED or a REQUIRED_ENV is not pinned,
#        other = error.
set -euo pipefail

usage="usage: check-secret-pins.sh <planfile> <default-project> [REQUIRED_ENV...]"
plan="${1:?$usage}"
default_project="${2:?$usage}"
shift 2

command -v gcloud >/dev/null || { echo "::error::gcloud not found." >&2; exit 1; }

# To a file the trap removes, as in check-destroys.sh.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
terraform show -json "$plan" >"$work/plan.json"

# The search descends to any depth, since a Job has its containers one template
# deeper than a service.
pins="$(jq -r --arg project "$default_project" '
  (.resource_changes // [])[]
  | select(.type == "google_cloud_run_v2_service" or .type == "google_cloud_run_v2_job")
  | select(.change.after != null)
  | .address as $addr
  | (.change.after.project // $project) as $proj
  | .change.after
  | ..
  | objects
  | select(has("value_source"))
  | .name as $name
  | .value_source[]?
  | .secret_key_ref[]?
  | select((.secret | type) == "string" and (.version | type) == "string")
  | select(.version | test("^[0-9]+$"))
  | [$proj, .secret, .version, $addr, $name]
  | @tsv
' "$work/plan.json" | sort -u)"

# Secrets whose first version this plan may write, as project<TAB>secret_id.
created="$(jq -r --arg project "$default_project" '
  (.resource_changes // [])[]
  | select(.change.actions | index("create"))
  | if .type == "google_secret_manager_secret" then
      [(.change.after.project // $project), .change.after.secret_id]
    elif .type == "google_secret_manager_secret_version" then
      .change.after.secret
      | strings
      | capture("^projects/(?<p>[^/]+)/secrets/(?<s>[^/]+)$")
      | [.p, .s]
    else
      empty
    end
  | @tsv
' "$work/plan.json")"

bad=0
for required in "$@"; do
  if ! cut -f5 <<<"$pins" | grep -qxF "$required"; then
    echo "::error::No numeric secret pin for $required in this plan. Either the stack no longer pins it or this script no longer reads the plan's shape."
    bad=1
  fi
done

if [ -z "$pins" ]; then
  echo "No pinned secret versions in this plan."
  exit "$((bad ? 3 : 0))"
fi

while IFS=$'\t' read -r project secret version address name; do
  # A secret_key_ref may name a secret in full (projects/<p>/secrets/<s>).
  if [[ "$secret" == projects/*/secrets/* ]]; then
    project="${secret#projects/}"
    project="${project%%/*}"
    secret="${secret##*/}"
  fi
  label="$name: $project/$secret version $version ($address)"
  set +e
  state="$(gcloud secrets versions describe "$version" --secret="$secret" --project="$project" --format='value(state)' 2>"$plan.pins.err" </dev/null)"
  code=$?
  set -e
  if [ "$code" -ne 0 ]; then
    if grep -q "NOT_FOUND" "$plan.pins.err"; then
      if [ "$version" = "1" ] && grep -qxF "$project"$'\t'"$secret" <<<"$created"; then
        echo "ok: $label is created by this plan"
        continue
      fi
      echo "::error::$label does not exist."
      bad=1
      continue
    fi
    cat "$plan.pins.err" >&2
    echo "::error::Could not describe $label (exit $code)."
    exit 1
  fi
  if [ "$state" = "ENABLED" ]; then
    echo "ok: $label is ENABLED"
  else
    echo "::error::$label is ${state:-in no state}, not ENABLED. A revision that mounts it cannot start."
    bad=1
  fi
done <<<"$pins"

if [ "$bad" -ne 0 ]; then
  exit 3
fi
