#!/usr/bin/env bash
# Fails when a saved Terraform plan takes a v2 setting away from a Cloud Run
# service or Job whose image still reads it.
#
# The images are deployed by the apis, ai and website repositories, so a plan
# can drop a setting before the release that stops reading it is serving. The
# setting then falls to the code's default, which is off: an apis image that
# reads the DFO_V2_MOUNT_* settings answers 404 on every /v2 route without
# them, and an assistant without V2_COMPONENTS_ENABLED marks each conversation
# it opens as converted for good. Terraform sees only an environment change, so
# the plan itself shows nothing wrong.
#
# A v2 setting is an environment variable whose name holds `V2_`, or one of the
# four other names in the API's v2_settings map.
# For each one a plan removes, the script finds the commit the running image
# was built from, fetches that commit from the public service repository, and
# searches its source for the name in any case. The API's settings classes add
# the DFO_, DFO_SEARCH_ or DATASETS_ prefix themselves, so its names count
# without it too.
#
# The commit is the image's tag. The website deploys by digest, so for a
# digest the script asks Artifact Registry for the tag, which needs
# artifactregistry.tags.list (roles/viewer holds it). An image or commit it
# cannot read fails the check, since it cannot tell what that image reads. A
# plan that removes no v2 setting needs no lookup and no network.
#
# There is no label to override it. Deploy the release that stops reading the
# setting, then run the plan again.
#
# Usage: check-live-settings.sh <planfile>   # run from the stack's terraform dir
# Exit:  0 = no image reads a setting the plan removes, 3 = one does,
#        other = error, an image that cannot be read included.
set -euo pipefail

plan="${1:?usage: check-live-settings.sh <planfile>}"
github="https://github.com/DevelopmentFinanceObservatory"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# The JSON goes to a file first, as in check-destroys.sh. It holds every value
# of the plan in plain text, so it goes where the trap removes it.
terraform show -json "$plan" >"$work/plan.json"

# One line per removed setting: image, setting, resource address. A Job holds
# its containers one template deeper than a service.
removed="$(jq -r '
  def containers: (.template[0]? // {}) | (.template[0]? // .) | .containers // [];
  (.resource_changes // [])[]
  | select(.type == "google_cloud_run_v2_service" or .type == "google_cloud_run_v2_job")
  | select(.change.before != null and .change.after != null)
  | .address as $address
  | ([.change.after | containers[] | .env[]?.name] | unique) as $kept
  | .change.before | containers[]
  | .image as $image
  | .env[]?.name
  | select(test("(^|_)V2_") or IN("DATASETS_PRINCIPAL_SOURCE", "DFO_TAKEDOWN_COMPONENTS",
      "DFO_SEARCH_CACHE_LAYERS", "DFO_ADMISSION"))
  | select(. as $name | $kept | index($name) | not)
  | [$image, ., $address]
  | @tsv
' "$work/plan.json" | sort -u)"

if [ -z "$removed" ]; then
  echo "This plan removes no v2 setting."
  exit 0
fi

# The commit an image was built from: its tag, or for a digest the tag the
# registry gives that digest.
commit_of() {
  local image="$1" tag
  case "$image" in
    *@sha256:*)
      tag="$(gcloud artifacts docker tags list "${image%@*}" --format='value(tag,version)' </dev/null)" || return 1
      # Both may be full resource names, so each is matched by its ending.
      tag="$(sed -nE "s/^.*([0-9a-f]{40})\t(.*[^0-9a-z])?${image##*@}$/\1/p" <<<"$tag" | sed q)"
      ;;
    *) tag="${image##*:}" ;;
  esac
  grep -xE '[0-9a-f]{40}' <<<"$tag"
}

# Fetches an image's source once, into a directory it prints.
source_of() {
  local image="$1" name dir commit
  name="${image##*/}"
  name="${name%%[@:]*}"
  dir="$work/$(sha256sum <<<"$image" | cut -c1-16)"
  if [ ! -d "$dir" ]; then
    case "$name" in
      dfo-apis | dfo-ai | dfo-website) ;;
      *) return 1 ;;
    esac
    commit="$(commit_of "$image")" || return 1
    git init -q "$dir.part" &&
      git -C "$dir.part" fetch -q --depth=1 "$github/${name#dfo-}" "$commit" &&
      mv "$dir.part" "$dir" || return 1
  fi
  echo "$dir"
}

reads=0
while IFS=$'\t' read -r image setting address; do
  dir="$(source_of "$image")" || {
    echo "::error::$address loses $setting, and the source of its image $image cannot be read, so nothing shows that the image works without it."
    exit 1
  }
  field="${setting#DFO_}"
  field="${field#SEARCH_}"
  field="${field#DATASETS_}"
  # `admission` alone is a common word in the API's source, so only a settings
  # field of that name counts.
  [ "$setting" != DFO_ADMISSION ] || field='admission: Literal'
  # The application's own code: no tests, no prose, no generated documents, and
  # no release tooling, which runs outside the image.
  if found="$(git -C "$dir" grep -liwE "$setting|$field" FETCH_HEAD -- \
    '*.py' '*.ts' '*.tsx' '*.js' '*.mjs' \
    ':(glob,exclude)**/test/**' ':(glob,exclude)**/tests/**' ':(exclude)*.test.*' \
    ':(exclude)scripts/' ':(exclude)deploy/' ':(exclude).github/' ':(exclude)contract/' ':(exclude)evals/' ':(exclude)prototypes/')"; then
    echo "::error::$address loses $setting, which its running image still reads (${image##*/}, $(head -n1 <<<"${found//FETCH_HEAD:/}")). Deploy the release that stops reading it first."
    reads=1
  else
    # git grep exits 1 for no match and higher for a failure.
    [ "$?" -eq 1 ] || { echo "::error::Could not search the source of $image."; exit 1; }
    echo "ok: $address loses $setting, which ${image##*/} does not read"
  fi
done <<<"$removed"

[ "$reads" -eq 0 ] || exit 3
