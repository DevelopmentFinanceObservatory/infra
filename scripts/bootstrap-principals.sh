#!/usr/bin/env bash
# Create or change a stack's hand-made principals secret, so that no address
# sits in this public repository or in a plan log. The secret is an object of
# objects of strings, each inner object keyed by labels that name resources in
# Terraform state and plan output:
#   {"readers": {"team": "group:readers@example.org"},
#    "alerts": {"team": "alerts@example.org"}}
# infra/modules/principals-secret/README.md has the rules and describes each
# mode.
#
#   bootstrap-principals.sh PROJECT SECRET_NAME JSON_FILE   create from a file
#   bootstrap-principals.sh edit PROJECT SECRET_NAME        change in $EDITOR
#   bootstrap-principals.sh grant PROJECT SECRET_NAME       grant the planner
#
# Create skips or repeats each step harmlessly, so a rerun finishes one that
# stopped part way. Its grant comes last because the planner account does not
# exist until the foundation stack first applies. The foundation stack makes the
# same grant, but a stack's first plan can run before that.
#
# `edit` needs only the rights to list, read and add versions. The editor must
# wait until the file is closed (for example `code --wait`). Any non-zero editor
# exit stops with nothing written, and macOS /usr/bin/vi can exit 1 after :wq
# when a command error happened in the session. Run `edit` again, or set EDITOR.
#
# Each version replaces the whole secret, so a write built from an older version
# would drop the entries a newer one added. The script therefore reads the
# latest version again just before it writes. AddSecretVersion takes no etag, so
# a concurrent writer can still land between the two calls.
set -euo pipefail

usage() {
  echo "usage: $(basename "$0") PROJECT SECRET_NAME JSON_FILE" >&2
  echo "       $(basename "$0") edit PROJECT SECRET_NAME" >&2
  echo "       $(basename "$0") grant PROJECT SECRET_NAME" >&2
  exit 2
}

mode=create
case "${1:-}" in
edit | grant)
  mode=$1
  shift
  [ "$#" -eq 2 ] || usage
  ;;
*)
  [ "$#" -eq 3 ] || usage
  json_file=$3
  ;;
esac

project=$1
secret_name=$2

planner="serviceAccount:dfo-infra-planner@${project}.iam.gserviceaccount.com"

for cmd in gcloud jq; do
  command -v "$cmd" >/dev/null || { echo "error: $cmd not found on PATH" >&2; exit 1; }
done

if [ "$mode" = create ]; then
  [ -f "$json_file" ] || { echo "error: $json_file is not a file" >&2; exit 1; }
fi

[[ "$project" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || { echo "error: $project is not a GCP project id" >&2; exit 1; }
[[ "$secret_name" =~ ^[A-Za-z0-9_-]{1,255}$ ]] || { echo "error: $secret_name is not a Secret Manager secret name" >&2; exit 1; }

# The file infra/modules/principals-secret reads at plan, so both sides apply
# the same rules. The secret is <namespace>-<stack>-principals.
schemas="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/infra/modules/principals-secret/schemas.json"
stack=$(sed -nE 's/^.+-([a-z0-9]+)-principals$/\1/p' <<<"$secret_name")
schema=$(jq -ce --arg stack "$stack" '.stacks[$stack] // empty' "$schemas") || {
  echo "error: $secret_name names no stack in $schemas ($(jq -r '.stacks | keys | join(", ")' "$schemas")), so it has no schema" >&2
  exit 1
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
canonical="$work/canonical.json"

# repeats_key <file>: returns 0 when an object repeats a key, 1 when none does,
# and 2 when jq fails, with its error, which gives positions and not content, in
# $work/repeats.err. jq keeps the last of a repeated key, so a repeat shows as a
# leaf in the file's event stream that the parsed documents lack.
repeats_key() {
  local file_leaves parsed_leaves
  file_leaves=$(jq -cn --stream '[inputs | select(length == 2)] | length' "$1" 2>"$work/repeats.err") || return 2
  parsed_leaves=$(jq -cs '[.[] | tostream | select(length == 2)] | length' "$1" 2>"$work/repeats.err") || return 2
  [ "$file_leaves" = "$parsed_leaves" ] && return 1
  return 0
}

# validate <file> <label>: refuses content that breaks a rule, and otherwise
# writes jq's compact, key-sorted form to $canonical.
validate() {
  local file=$1 label=$2 docs problems repeat_status=0

  docs=$(jq -cs . "$file") || { echo "error: $label is not valid JSON" >&2; return 1; }
  jq -e 'length == 1 and (.[0] | type) == "object"' <<<"$docs" >/dev/null ||
    { echo "error: $label must hold exactly one JSON object" >&2; return 1; }

  repeats_key "$file" || repeat_status=$?
  case "$repeat_status" in
  0) echo "error: $label repeats a key" >&2; return 1 ;;
  1) ;;
  *) cat "$work/repeats.err" >&2; echo "error: could not check $label for a repeated key" >&2; return 1 ;;
  esac

  jq -cjS '.[0]' <<<"$docs" >"$canonical" || return 1

  # The messages never quote the file, since a label or a top-level key may be
  # an address. A position counts the top-level keys in the file's order, from
  # 1.
  problems=$(jq -r --argjson schema "$schema" --argjson patterns "$(jq -c . "$schemas")" \
    --argjson order "$(jq -c '.[0] | keys_unsorted' <<<"$docs")" '
    . as $doc
    | ([$order | to_entries[] | select(.value as $key | $schema | has($key) | not) | .key + 1] as $extra
        | if ($extra | length) == 0 then empty
          else "\($extra | length) unexpected top-level \(if ($extra | length) == 1 then "key at position" else "keys at positions" end) \($extra | join(", "))" end),
      ($schema | to_entries[] | .key as $k | .value as $rule | $patterns.forms[$rule.form] as $form
        | if ($doc | has($k) | not) then
            if $rule.optional then empty else "missing top-level key \($k)" end
          elif ($doc[$k] | type) != "object" then "\($k) must be an object"
          else $doc[$k] as $obj
            | (if ($obj | length) < $rule.min then "\($k) must hold at least \($rule.min) entry" else empty end),
              (if any($obj | keys[]; test($patterns.label) | not) then "\($k) has a label outside lower-case letters, digits, hyphens and underscores" else empty end),
              (if any($obj[]; (type != "string") or (test($form.pattern) | not)) then "each \($k) value must be \($form.says)" else empty end),
              (if any($obj[]; (type == "string") and (length < $patterns.min_length or (sub($patterns.prefix; "") | length) < $patterns.min_length)) then "each \($k) value and its address must be at least \($patterns.min_length) characters, so CI can mask them" else empty end),
              (if ([$obj[]] | length) != ([$obj[]] | unique | length) then "\($k) holds the same value under two labels" else empty end)
          end)
  ' "$canonical") || { echo "error: could not check $label against the $secret_name schema" >&2; return 1; }
  if [ -n "$problems" ]; then
    printf 'error: %s does not match the %s schema:\n' "$label" "$secret_name" >&2
    printf '  %s\n' "${problems//$'\n'/$'\n  '}" >&2
    return 1
  fi
}

# read_latest: sets $latest to the latest enabled version, empty when there is
# none. Returns 1 when the secret does not exist, and exits on any other
# failure.
read_latest() {
  local err="$work/versions-list.err"
  if latest=$(gcloud secrets versions list "$secret_name" --project="$project" \
    --filter="state:ENABLED" --sort-by="~createTime" --limit=1 --format="value(name.basename())" 2>"$err"); then
    return 0
  fi
  if grep -q NOT_FOUND "$err"; then
    return 1
  fi
  cat "$err" >&2
  echo "error: could not list the versions of $secret_name in $project" >&2
  exit 1
}

# add_version <started_from>: refuses when the latest enabled version is not the
# one the change started from (empty for a first version).
add_version() {
  local started_from=$1
  read_latest || { echo "error: $secret_name no longer exists in $project" >&2; exit 1; }
  if [ "$latest" != "$started_from" ]; then
    if [ -z "$started_from" ]; then
      echo "error: $secret_name now has version $latest; change it with: $(basename "$0") edit $project $secret_name" >&2
    else
      echo "error: the latest version of $secret_name is $latest, not $started_from; run edit again to start from it" >&2
    fi
    exit 1
  fi
  gcloud secrets versions add "$secret_name" --project="$project" --data-file="$canonical"
}

grant_planner() {
  local err="$work/grant.err" again cause
  again="$(basename "$0") grant $project $secret_name"
  if gcloud secrets add-iam-policy-binding "$secret_name" --project="$project" \
    --member="$planner" --role="roles/secretmanager.secretAccessor" >/dev/null 2>"$err"; then
    return 0
  fi
  cat "$err" >&2
  if grep -q 'does not exist' "$err"; then
    echo "error: the service account ${planner#serviceAccount:} does not exist yet; the foundation stack creates it." >&2
    cause="foundation's first apply has created the planner account"
  else
    echo "error: could not grant ${planner#serviceAccount:} access to $secret_name in $project" >&2
    cause="you hold secretmanager.secrets.getIamPolicy and secretmanager.secrets.setIamPolicy on the secret (roles/secretmanager.admin holds both)"
    [ "$mode" = create ] || cause+=", or have corrected the secret name"
  fi
  [ "$mode" != create ] || echo "$secret_name and its version are written." >&2
  echo "Once $cause, run: $again" >&2
  exit 1
}

if [ "$mode" = grant ]; then
  grant_planner
  echo "${planner#serviceAccount:} can read ${secret_name} in ${project}"
  exit 0
fi

if [ "$mode" = create ]; then
  # Before any gcloud call, so that a malformed file never becomes the version
  # the stack reads.
  validate "$json_file" "$json_file" || exit 1
  if ! read_latest; then
    gcloud secrets create "$secret_name" --project="$project" --replication-policy=automatic
    latest=""
  fi
  if [ -n "$latest" ]; then
    gcloud secrets versions access "$latest" --secret="$secret_name" --project="$project" >"$work/current.json" ||
      { echo "error: could not read version $latest of $secret_name in $project" >&2; exit 1; }
    cmp -s "$canonical" "$work/current.json" ||
      { echo "error: $secret_name already has version $latest in $project with content that differs from $json_file; change it with: $(basename "$0") edit $project $secret_name" >&2; exit 1; }
    echo "${secret_name} in ${project} already holds this content as version ${latest}"
  else
    add_version ""
    echo "${secret_name} in ${project} has its first version in canonical form"
  fi
  grant_planner
  exit 0
fi

read_latest ||
  { echo "error: $secret_name does not exist in $project; create it with: $(basename "$0") $project $secret_name JSON_FILE" >&2; exit 1; }
[ -n "$latest" ] ||
  { echo "error: $secret_name has no enabled version in $project; write one with: $(basename "$0") $project $secret_name JSON_FILE" >&2; exit 1; }
started_from=$latest

gcloud secrets versions access "$started_from" --secret="$secret_name" --project="$project" >"$work/current.json" ||
  { echo "error: could not read version $started_from of $secret_name in $project" >&2; exit 1; }

# The raw bytes go to the editor when the stored version repeats a key, is not
# valid JSON or could not be checked, since pretty-printing would drop a repeat
# before validation could see it. $presented is the copy the editor was last
# given.
edited="$work/principals.json"
presented="$work/presented.json"
repeat_status=0
repeats_key "$work/current.json" || repeat_status=$?
if [ "$repeat_status" -ne 1 ] || ! jq -S . "$work/current.json" >"$edited" 2>/dev/null; then
  cp "$work/current.json" "$edited"
fi
cp "$edited" "$presented"

refused=""
unchanged=""
while true; do
  editor_status=0
  sh -c "${VISUAL:-${EDITOR:-vi}} \"\$@\"" sh "$edited" || editor_status=$?
  unchanged=""
  cmp -s "$presented" "$edited" && unchanged=1
  if [ "$editor_status" -ne 0 ]; then
    echo "error: the editor exited with status $editor_status; nothing was written. Run edit again, or set EDITOR to another editor." >&2
    exit 1
  fi
  if [ -n "$unchanged" ] && [ -n "$refused" ]; then
    echo "error: the refused copy was left unchanged; nothing was written" >&2
    exit 1
  fi
  validate "$edited" "the edited file" && break
  refused=1
  cp "$edited" "$presented"
  echo "the editor opens again on the same copy; leave it unchanged to stop with nothing written" >&2
done

# The stored bytes decide, so any save rewrites a stored version that is not
# canonical.
if cmp -s "$canonical" "$work/current.json"; then
  if [ -n "$unchanged" ]; then
    echo "no change to ${secret_name} version ${started_from}; nothing written. If your editor returned before you saved, set EDITOR to a command that waits (for example \`code --wait\`)."
  else
    echo "no change to ${secret_name} version ${started_from}; nothing written"
  fi
  exit 0
fi

add_version "$started_from"

echo "${secret_name} in ${project} has a new latest version in canonical form"
