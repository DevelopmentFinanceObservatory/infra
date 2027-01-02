#!/usr/bin/env bash
# Fails when a saved Terraform plan takes a v2 setting away from a Cloud Run
# service or Job whose image still reads it.
#
# The apis, ai and website repositories deploy the images, so a plan can drop a
# setting before the release that stops reading it is serving. The setting then
# falls to the code's default, which is off: an apis image that reads the
# DFO_V2_MOUNT_* settings answers 404 on every /v2 route, and an assistant
# without V2_COMPONENTS_ENABLED marks each conversation it opens as converted
# for good.
#
# No label overrides it. Deploy the release that stops reading the setting, then
# run the plan again.
#
# A v2 setting has `V2_` in its name, or is one of the four other names in the
# API's v2_settings map. The script searches for it in the commit the running
# image was built from, which is the image's tag. The website deploys by digest,
# so the tag comes from Artifact Registry, which needs
# artifactregistry.tags.list (in roles/viewer). An image or commit it cannot
# read fails the check.
#
# Usage: check-live-settings.sh <planfile>   # run from the stack's terraform dir
# Exit:  0 = no image reads a setting the plan removes, 3 = one does,
#        other = error, an image that cannot be read included.
set -euo pipefail

plan="${1:?usage: check-live-settings.sh <planfile>}"
github="https://github.com/DevelopmentFinanceObservatory"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# To a file the trap removes, as in check-destroys.sh.
terraform show -json "$plan" >"$work/plan.json"

# A Job has its containers one template deeper than a service.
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
  # The API's settings classes add these prefixes themselves, so its source may
  # have the name without them.
  field="${setting#DFO_}"
  field="${field#SEARCH_}"
  field="${field#DATASETS_}"
  # `admission` alone is a common word in the API's source, so only a settings
  # field of that name counts.
  [ "$setting" != DFO_ADMISSION ] || field='admission: Literal'
  # The application's own code: no tests, prose or generated documents, and no
  # release tooling, which runs outside the image.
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
