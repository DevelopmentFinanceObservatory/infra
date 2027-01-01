# shellcheck shell=bash
# The one table of the DevelopmentFinanceObservatory repos and their GitHub
# Environments, sourced by every script that writes or audits GitHub settings,
# so they cannot disagree. It targets bash 3.2 (macOS's), which has no
# associative arrays.
#
# Branches are pinned here. If they were read from GitHub's default_branch, a
# repo-settings change could move which branch mints the WIF-trusted deployer
# identity with nothing here reporting it. They mirror the deploy_branch fields
# of var.github_repositories in infra/<env>/foundation/env.auto.tfvars, which
# form the ref half of each deployer's WIF binding. That binding enforces the
# boundary. When the two disagree, the next deploy fails at the auth step.

GITHUB_OWNER=DevelopmentFinanceObservatory

# Every GitHub Environment, one per line:
#   <repo> <environment> <branch> <reviewers>
# <branch> is the one branch the environment admits, or `-` for no branch
# policy. <reviewers> is the org team whose approval each job waits for, or `-`
# for none.
#
# infra has no repo-level WIF values, so a job that declares no environment
# cannot authenticate:
#   dev-plan    the dev planner. No branch policy, since plan.yml runs on
#               pull_request, whose refs/pull/<n>/merge ref any branch
#               policy refuses.
#   dev         the dev applier.
#   plan        the prod planner, and a CLOUDFLARE_API_TOKEN that is
#               read-only, with no Logs permission.
#   production  the prod applier, and a CLOUDFLARE_API_TOKEN that needs Logs
#               Write on the zone for the edge-logs stack.
# dcp's `dev` also has the dfo-pin App key and its `production` the dfo-release
# key. docs' environments have the corpus bucket and publisher identity, and
# corpus-production also has dfo-dev's bucket name, for the promote job.
REPO_ENVIRONMENTS="
infra    dev-plan    -     -
infra    dev         dev   -
infra    plan        main  release
infra    production  main  release
ai       dev         dev   -
ai       production  main  release
apis     dev         dev   -
apis     production  main  release
dcp      dev         dev   -
dcp      production  main  release
website  dev         dev   -
website  production  main  release
docs     corpus-staging     dev   -
docs     corpus-production  main  release
"

org_repos() {
    printf '%s' "infra dcp apis ai website pipelines docs ontology spec-kit skills"
}

org_repo() {
    case " $(org_repos) " in
    *" ${1:-} "*) [ -n "${1:-}" ] && printf '%s/%s' "$GITHUB_OWNER" "$1" ;;
    *) return 1 ;;
    esac
}

# infra's prod plans and applies run from main. Elsewhere, workflow_run and
# scheduled workflows run the code dfo-dev runs.
default_branch() {
    org_repo "${1:-}" >/dev/null || return 1
    case "$1" in
    infra) printf 'main' ;;
    *) printf 'dev' ;;
    esac
}

repo_environments() {
    org_repo "${1:-}" >/dev/null || return 1
    printf '%s\n' "$REPO_ENVIRONMENTS" | awk -v r="$1" '$1 == r { print $2, $3, $4 }'
}

environment_branch() {
    local branch
    branch="$(repo_environments "${1:-}" | awk -v e="${2:-}" '$1 == e { print $2 }')" || return 1
    [ -n "$branch" ] || return 1
    printf '%s' "$branch"
}

deploy_environment() {
    case "${1:-}" in
    dfo-dev) printf 'dev' ;;
    dfo-prod) printf 'production' ;;
    *) return 1 ;;
    esac
}

plan_environment() {
    case "${1:-}" in
    dfo-dev) printf 'dev-plan' ;;
    dfo-prod) printf 'plan' ;;
    *) return 1 ;;
    esac
}

deploy_stacks() {
    case "${1:-}" in
    dfo-dev | dfo-prod) printf '%s' "ai apis dcp website" ;;
    *) return 1 ;;
    esac
}

# A <stack> of the form <env>/<stack> names another environment's root.
deploy_tf_dir() {
    case "$2" in
    */*) printf '%s' "infra/$2" ;;
    *) printf '%s' "infra/$1/$2" ;;
    esac
}

# load_deploy_target <env> <stack> sets DEPLOY_REPO, DEPLOY_GH_ENV and
# DEPLOY_BRANCH in the caller's shell. When it returns 1 they are empty.
# shellcheck disable=SC2034 # the DEPLOY_* outputs are read by the sourcing script
load_deploy_target() {
    local env="${1:-}" stack="${2:-}" stacks gh_env branch
    DEPLOY_REPO="" DEPLOY_GH_ENV="" DEPLOY_BRANCH=""

    if ! stacks="$(deploy_stacks "$env")"; then
        echo "ERROR: unknown environment '$env' (expected dfo-dev or dfo-prod)." >&2
        return 1
    fi
    case " $stacks " in
    *" $stack "*) [ -n "$stack" ] ;;
    *) false ;;
    esac || {
        echo "ERROR: stack '$stack' is not a deploy target in $env (known: $stacks); see scripts/deploy-targets.sh." >&2
        return 1
    }
    gh_env="$(deploy_environment "$env")"
    branch="$(environment_branch "$stack" "$gh_env")" || {
        echo "ERROR: REPO_ENVIRONMENTS lists no '$gh_env' environment for $stack." >&2
        return 1
    }
    DEPLOY_REPO="$(org_repo "$stack")"
    DEPLOY_GH_ENV="$gh_env"
    DEPLOY_BRANCH="$branch"
}

# handoff_targets <env> <stack> prints where scripts/handoff.sh writes the
# stack's values, one per line:
#   <owner>/<repo> <environment> <branch> <values>
# <values> is the deploy_values key for that environment.
handoff_targets() {
    local env="${1:-}" stack="${2:-}" plan_env apply_env corpus_env
    if [ "$stack" = docs-corpus ]; then
        case "$env" in
        dfo-dev) corpus_env=corpus-staging ;;
        dfo-prod) corpus_env=corpus-production ;;
        *)
            echo "ERROR: unknown environment '$env' (expected dfo-dev or dfo-prod)." >&2
            return 1
            ;;
        esac
        printf '%s %s %s %s\n' "$(org_repo docs)" "$corpus_env" "$(environment_branch docs "$corpus_env")" docs-corpus
        return 0
    fi
    if [ "$stack" = infra ]; then
        if ! plan_env="$(plan_environment "$env")"; then
            echo "ERROR: unknown environment '$env' (expected dfo-dev or dfo-prod)." >&2
            return 1
        fi
        apply_env="$(deploy_environment "$env")"
        printf '%s %s %s %s\n' \
            "$(org_repo infra)" "$plan_env" "$(environment_branch infra "$plan_env")" infra-plan \
            "$(org_repo infra)" "$apply_env" "$(environment_branch infra "$apply_env")" infra-apply
        return 0
    fi
    load_deploy_target "$env" "$stack" || return 1
    printf '%s %s %s %s\n' "$DEPLOY_REPO" "$DEPLOY_GH_ENV" "$DEPLOY_BRANCH" "$stack"
}

# deploy_values <values> <env> prints every GitHub variable and secret one
# environment's workflows read, one per line:
#   <var|secret> <NAME> <root> <output>
# <root> is the stack whose Terraform root has <output> in <env>, or
# <env>/<stack> for a root in a named environment. <values> is a service stack,
# infra-plan, infra-apply or docs-corpus.
#
# Terraform stores no null output, so an output whose resource is off looks the
# same as one that is not applied. The `[ "$2" = dfo-prod ]` guards keep every
# listed output required, so a dfo-prod handoff before the apply that creates
# the output still fails. JOB_LANGFUSE_EXPORT (langfuse_export_enabled) and
# EXPORT_JOB_WEBSITE (event_export_enabled) have a resource in dfo-prod alone,
# by a flag in the stack's tfvars. DOCS_CORPUS_STAGING_BUCKET is dfo-dev's
# bucket, which the promote job copies a version out of.
# JOBS_HARNESS_MAINTENANCE makes dfo-ai's deploy move those Jobs to each new
# image. dfo-dev has the Jobs too, and there an operator picks their image.
#
# REGION and PROJECT_ID come from foundation, which owns the Artifact Registry
# repos the image path names, so the image path and AR_REPO cannot disagree.
# DFO_SITE_ORIGIN is baked into the dcp image at build time, so the dcp handoff
# needs the website stack applied first.
deploy_values() {
    local common
    case "${2:-}" in
    dfo-dev | dfo-prod) ;;
    *) return 1 ;;
    esac
    common="var REGION foundation region
var PROJECT_ID foundation project_id
secret WIF_PROVIDER foundation workload_identity_provider
secret WIF_SA foundation ${1:-}_deployer_service_account"
    case "${1:-}" in
    infra-plan)
        printf '%s\n' \
            "var WIF_PROVIDER foundation workload_identity_provider" \
            "var WIF_PLAN_SA foundation planner_service_account"
        ;;
    infra-apply)
        printf '%s\n' \
            "var WIF_PROVIDER foundation workload_identity_provider" \
            "var WIF_APPLY_SA foundation applier_service_account"
        ;;
    docs-corpus)
        printf '%s\n' \
            "var GCP_WIF_PROVIDER foundation workload_identity_provider" \
            "var DOCS_CORPUS_BUCKET website docs_corpus_bucket_name" \
            "var DOCS_PUBLISHER_SERVICE_ACCOUNT website docs_publisher_service_account"
        if [ "$2" = dfo-prod ]; then
            printf '%s\n' "var DOCS_CORPUS_STAGING_BUCKET dfo-dev/website docs_corpus_bucket_name"
        fi
        ;;
    ai)
        printf '%s\n' "$common" \
            "var AR_REPO foundation artifact_registry_datacommons_repository_id" \
            "var SERVICE_AI ai service_name" \
            "var JOB_DATASETS_REFERENCE_GATE apis datasets_reference_gate_job_name"
        if [ "$2" = dfo-prod ]; then
            printf '%s\n' \
                "var JOB_LANGFUSE_EXPORT ai langfuse_export_job_name" \
                "var JOBS_HARNESS_MAINTENANCE ai harness_maintenance_job_list"
        fi
        ;;
    apis)
        printf '%s\n' "$common" \
            "var AR_REPO foundation artifact_registry_datacommons_repository_id" \
            "var SERVICE_APIS apis service_name" \
            "var SERVICE_WORKER apis datasets_worker_service_name" \
            "var JOB_DATASETS_MIGRATE apis datasets_migrate_job_name" \
            "var JOB_DATASETS_MAINTENANCE apis datasets_maintenance_job_name" \
            "var JOB_PRESENTATION_MIGRATE apis presentation_migrate_job_name" \
            "var JOB_ORIGIN_CATALOGUE apis origin_catalogue_job_name" \
            "var JOB_ORIGIN_CATALOGUE_CANDIDATE apis origin_catalogue_candidate_job_name" \
            "var JOB_GRAPH_RELEASE apis graph_release_job_name" \
            "var JOB_SEARCH_CATALOGUE apis search_catalogue_job_name"
        ;;
    dcp)
        printf '%s\n' "$common" \
            "var AR_REPO foundation artifact_registry_datacommons_repository_id" \
            "var AR_CACHE_REPO foundation artifact_registry_dcp_build_cache_repository_id" \
            "var DFO_SITE_ORIGIN website website_url"
        ;;
    website)
        printf '%s\n' "$common" \
            "var AR_REPO foundation artifact_registry_website_repository_id" \
            "var SERVICE_WEBSITE website service_name" \
            "var MIGRATE_JOB_WEBSITE website migrate_job_name" \
            "var SHARE_MIGRATE_JOB_WEBSITE website share_migrate_job_name" \
            "var LIBRARY_SHARE_CHECK_JOB_WEBSITE website library_share_check_job_name" \
            "var CONVERSATION_ERASE_JOB_WEBSITE website conversation_erase_job_name"
        if [ "$2" = dfo-prod ]; then
            printf '%s\n' "var EXPORT_JOB_WEBSITE website export_job_name"
        fi
        ;;
    *) return 1 ;;
    esac
}
