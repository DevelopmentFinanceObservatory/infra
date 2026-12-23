# v2 API deployment identity

Only a push to the protected `v2` branch of `DevelopmentFinanceObservatory/apis`, or a `workflow_dispatch` from it, that runs `deploy-v2.yml` through the reusable `deploy.yml` job in the `v2` environment can use this provider. The dispatch is the rollback route: it runs the `v2` tip's workflow and deploys the ancestor its `target_sha` input names. The `infra/dfo-v2/*` roots apply by hand, so apply this root and `infra/dfo-v2/apis`, which carries the deployer's floor rollback role, before a rollback dispatch. The rehearsal uses a different pool. This root gives the deployer no resource permissions.

Use the private state bucket in `v2-fin-observatory`. Run `terraform init -lockfile=readonly`, `terraform validate` and `terraform plan` from here. Compare the numeric repository ID and both [workflow claims](https://docs.github.com/en/actions/reference/security/oidc) with the reviewed caller and reusable workflow. Keep the environment restricted to the branch named `v2`.

The environment secrets `WIF_PROVIDER` and `WIF_SA` hold the provider name and service account email from the outputs. No account key is needed. Verify authentication on the push run separately from resource authorization. Check the provider and account before granting registry or service access.

## Environment handoff

The first push after APIs #806 resolved the image name and authenticated successfully. Before granting resource access, compare `gh variable list --repo DevelopmentFinanceObservatory/apis --env v2` with these inputs and the approved plans. Verify the names again against the actual services and jobs before rerunning deployment.

| GitHub variable                  | Isolated target                     |
| -------------------------------- | ----------------------------------- |
| `PROJECT_ID`                     | `v2-fin-observatory`                |
| `REGION`                         | `northamerica-northeast1`           |
| `AR_REPO`                        | `datacommons`                       |
| `SERVICE_APIS`                   | `dfo-v2-apis`                       |
| `SERVICE_WORKER`                 | `dfo-v2-datasets-worker`            |
| `JOB_DATASETS_MIGRATE`           | `dfo-v2-datasets-migrate`           |
| `JOB_PRESENTATION_MIGRATE`       | `dfo-v2-presentation-migrate`       |
| `JOB_ORIGIN_CATALOGUE`           | `dfo-v2-origin-catalogue`           |
| `JOB_ORIGIN_CATALOGUE_CANDIDATE` | `dfo-v2-origin-catalogue-candidate` |
| `JOB_SEARCH_CATALOGUE`           | `dfo-v2-search-catalogue`           |
| `JOB_DATASETS_MAINTENANCE`       | `dfo-v2-datasets-maintenance`       |
| `JOB_GRAPH_RELEASE`              | `dfo-v2-graph-release`              |
| `JOB_DATASETS_TAKEDOWN`          | `dfo-v2-datasets-takedown`          |

`JOB_DATASETS_TAKEDOWN` is optional. Set it after the ../apis apply that creates the Job (`consumers.tfvars`), since a deploy fails on a Job it cannot read.

## ai and website

The same pool holds a provider for each of `DevelopmentFinanceObservatory/ai` (`ai-deploy`) and `DevelopmentFinanceObservatory/website` (`website-deploy`). Each admits only its repository's numeric id, the ref `refs/heads/v2`, the GitHub Environment `v2`, a `push` or `workflow_dispatch`, a caller workflow named `deploy-v2.yml` at the `v2` tip, and that repository's reusable deploy workflow at the `v2` tip: `build-deploy.yml` for ai, `build-migrate-deploy.yml` for the website. Its tokens impersonate only that repository's deployer: `dfo-ai-deployer`, which ../foundation creates, and `dfo-website-deployer`, created here. Apply ../foundation before this root. `terraform test` compares each provider's whole condition with the string written out in tests/consumers.tftest.hcl, and checks each binding's member and role, against a mocked plan.

Set the outputs `consumer_workload_identity_providers` and `consumer_service_accounts` as `WIF_PROVIDER` and `WIF_SA` in each repository's `v2` environment. The registry writer grants sit in ../ai and ../website, and the service and Job grants in the shared stacks.

