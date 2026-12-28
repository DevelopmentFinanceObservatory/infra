#!/usr/bin/env bash
# Copies an environment's databases and saved files into v2-fin-observatory for a rehearsal,
# removes sessions and secrets, and deletes the copy. README.md gives the order and the approvals.
#
#   SOURCE=v2 ./copy.sh plan          read the source's sizes and newest backup, change nothing
#   SOURCE=v2 ./copy.sh restore       restore the newest daily backup into a new server
#   SOURCE=v2 ./copy.sh scrub         remove sessions, tokens, password hashes and key secrets
#   SOURCE=v2 ./copy.sh check         exit 1 while any of them is left
#   SOURCE=v2 ./copy.sh files         copy the saved files, after `check` passes
#   SOURCE=v2 ./copy.sh readers       list who can read the copy
#   SOURCE=v2 ./copy.sh delete        delete the server and the files, with no final backup
#
# SOURCE is `v2` for the trial on v2's own data, or `production`, which needs
# APPROVED_PRODUCTION_COPY=yes as well. Every write goes to v2-fin-observatory.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
target_project=v2-fin-observatory
region=europe-west1
databases=(website ai-sessions datasets presentation)

case "${SOURCE:-}" in
    v2)
        source_project=v2-fin-observatory
        source_server=dfo-v2-platform-postgres
        ;;
    production)
        source_project=prod-fin-observatory
        source_server=dfo-prod-platform-postgres
        if [ "${APPROVED_PRODUCTION_COPY:-}" != yes ]; then
            echo "A copy of production needs the owner's approval: set APPROVED_PRODUCTION_COPY=yes." >&2
            exit 2
        fi
        ;;
    *)
        echo "Set SOURCE to v2 or production." >&2
        exit 2
        ;;
esac

server="rehearsal-copy-$SOURCE"
# The saved files the conversion reads. ai's definition bucket is left out: nothing reads it here.
stores=(datasets-pinned datasets-working ai-materialisation-store)

run_sql() { # database, file
    gcloud sql instances execute-sql "$server" --project="$target_project" \
        --database="$1" --sql="@$2" --format=json
}

plan() {
    echo "Source server:"
    gcloud sql instances describe "$source_server" --project="$source_project" \
        --format='table(name,region,databaseVersion,settings.tier,settings.dataDiskSizeGb)'
    echo "Databases:"
    gcloud sql databases list --instance="$source_server" --project="$source_project" --format='value(name)'
    echo "Newest backups:"
    gcloud sql backups list --instance="$source_server" --project="$source_project" \
        --filter='status=SUCCESSFUL' --sort-by=~windowStartTime --limit=2 \
        --format='table(id,name,type,windowStartTime,location)'
    for store in "${stores[@]}"; do
        echo "Files:"
        gcloud storage du --summarize --readable-sizes "gs://$source_project-$store"
    done
}

restore() {
    local backup
    backup=$(gcloud sql backups list --instance="$source_server" --project="$source_project" \
        --filter='status=SUCCESSFUL' --sort-by=~windowStartTime --limit=1 --format='value(id)')
    if [ -z "$backup" ]; then
        echo "The source has no finished backup." >&2
        exit 1
    fi
    # A restore needs at least the source's disk.
    local disk
    disk=$(gcloud sql instances describe "$source_server" --project="$source_project" \
        --format='value(settings.dataDiskSizeGb)')
    # An empty server first: no public address, no backup of its own, no query text kept, and its
    # network endpoint open to the v2 project alone. A restore replaces its databases and users.
    gcloud sql instances create "$server" --project="$target_project" --region="$region" \
        --database-version=POSTGRES_18 --edition=enterprise --tier=db-custom-2-7680 \
        --availability-type=zonal --storage-size="$disk" --storage-auto-increase \
        --no-assign-ip --enable-private-service-connect --allowed-psc-projects="$target_project" \
        --ssl-mode=ENCRYPTED_ONLY --no-backup --no-deletion-protection \
        --no-insights-config-query-insights-enabled \
        --database-flags=cloudsql.iam_authentication=on,max_connections=300,log_statement=none,log_min_error_statement=panic,log_min_messages=panic \
        --data-api-access=ALLOW_DATA_API
    gcloud sql backups restore "$backup" --restore-instance="$server" --project="$target_project" \
        --backup-instance="$source_server" --backup-project="$source_project" --quiet
    # The restored logins carry the source's passwords.
    local user
    for user in $(gcloud sql users list --instance="$server" --project="$target_project" \
        --filter='type!=CLOUD_IAM_USER AND type!=CLOUD_IAM_SERVICE_ACCOUNT AND type!=CLOUD_IAM_GROUP' \
        --format='value(name)'); do
        gcloud sql users set-password "$user" --instance="$server" --project="$target_project" \
            --password="$(openssl rand -base64 36)"
    done
    gcloud sql users create "$(gcloud config get-value account 2>/dev/null)" --instance="$server" \
        --project="$target_project" --type=cloud_iam_user --database-roles=cloudsqlsuperuser
    echo "Run scrub now. Until it has run, the server holds the source's sessions and secrets."
}

scrub() {
    local database
    for database in "${databases[@]}"; do
        echo "$database"
        run_sql "$database" "$here/scrub.sql" >/dev/null
    done
}

check() {
    local database rows failed=0
    for database in "${databases[@]}"; do
        # check.sql always answers its own last row, so an unread answer is no pass.
        rows=$(run_sql "$database" "$here/check.sql" | jq -c '.results[]?.rows[]? | [.values[]?.value]')
        echo "$database: $rows"
        if [[ "$rows" != '["everything","checked",'* || "$rows" == *$'\n'* ]]; then
            failed=1
        fi
    done
    return "$failed"
}

files() {
    check
    local store
    for store in "${stores[@]}"; do
        # 30 days at most, whatever happens to the rehearsal, and no recoverable copy after that.
        gcloud storage buckets create "gs://$target_project-$server-$store" --project="$target_project" \
            --location="$region" --uniform-bucket-level-access --public-access-prevention \
            --soft-delete-duration=0
        gcloud storage buckets update "gs://$target_project-$server-$store" \
            --lifecycle-file="$here/delete-after-29-days.json"
        gcloud storage rsync --recursive "gs://$source_project-$store" "gs://$target_project-$server-$store"
    done
}

readers() {
    gcloud projects get-iam-policy "$target_project" --flatten='bindings[].members' \
        --filter='bindings.role:(roles/owner roles/editor roles/viewer roles/cloudsql.admin roles/cloudsql.editor roles/cloudsql.instanceUser roles/cloudsql.studioUser roles/storage.admin roles/storage.objectAdmin roles/storage.objectViewer)' \
        --format='table(bindings.role,bindings.members)'
    gcloud sql users list --instance="$server" --project="$target_project" --format='table(name,type)'
}

delete() {
    gcloud sql instances delete "$server" --project="$target_project" --quiet
    local store
    for store in "${stores[@]}"; do
        gcloud storage rm --recursive "gs://$target_project-$server-$store"
    done
    echo "Left of the copy (each list must be empty):"
    gcloud sql instances list --project="$target_project" --filter="name=$server" --format='value(name)'
    gcloud sql backups list --project="$target_project" --instance=- --filter="instance=$server" --format='value(id)'
    gcloud storage ls --project="$target_project" | grep "$server" || true
}

case "${1:-}" in
    plan | restore | scrub | check | files | readers | delete) "$1" ;;
    *)
        echo "Name a step: plan, restore, scrub, check, files, readers or delete." >&2
        exit 2
        ;;
esac
