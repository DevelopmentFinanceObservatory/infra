# Isolated website

This root runs the shared website stack in `v2-fin-observatory` as one private service, `dfo-v2-website`, with 1 vCPU and 2 GiB, zero to five instances and request-based CPU. Its database is `website` on `dfo-v2-platform-postgres`, schema-managed by the `dfo-v2-website-migrate` Job. Applying it incurs charges, so obtain approval first.

## What this root leaves out

The root links every stack file except these six, and replaces a seventh:

- `docs_publisher.tf`: no docs corpus publisher. The `dfo-v2-docs-corpus-v2-fin-observatory` bucket exists, empty, and `/docs` answers 500 until an operator copies a corpus version and its `current.json` into it.
- `docs_corpus_alert.tf` and `library_evergreen_alert.tf`: no log metrics, alert policies or uptime check.
- `library_share_check_schedule.tf`: no trigger or alerts for the Library share check Job, which runs here only by hand ("Stored-reference collector").
- `conversation_erase.tf`: no conversation erasure Job. Run `node dist/erase-conversations.cjs` by hand against this database if one is needed.
- `share_migrate_job.tf`: no share migration Job and no access to `dfo-v2-share-import-principal`. The v2 deploy workflow moves neither Job. `share_import_principal_secret_id` stays in env.auto.tfvars only because the stack declares it with no default.
- `token_keys.tf` is replaced by a local file that reads `dfo-v2-token-signing-key`, which ../apis creates, where the stack would create it. The service module grants the runtime account access to it.

`event_export_enabled` keeps its default of false, so there is no export Job, dataset or key. `sign_in_providers = []` mounts no OAuth client, and with no SES role or Turnstile widget there is no email sign-in either. `posthog_key = ""` sends no telemetry.

## Order

Apply ../foundation, ../platform, ../apis, ../deploy-identity and ../ai first. Pass the platform outputs `psc_service_attachment_uri` and `dns_name` as `TF_VAR_platform_psc_service_attachment_uri` and `TF_VAR_platform_dns_name`. The root builds its own network path to the database on `10.101.1.0/24`, because the stack builds it in main.tf beside the service. The operator who plans and applies needs permission to impersonate `dfo-infra-applier@v2-fin-observatory.iam.gserviceaccount.com` (`roles/iam.serviceAccountTokenCreator` on it), since sql_provider.tf runs the database provisioning scripts as that account.

## Access

Only a caller with `roles/run.invoker` on the service reaches it. The members of the `invokers` object in `dfo-v2-apis-principals` get the invoker and viewer roles here too (access.tf), and open it with `gcloud run services proxy dfo-v2-website --region=northamerica-northeast1 --project=v2-fin-observatory`. The runtime account `dfo-v2-website-run@v2-fin-observatory.iam.gserviceaccount.com` invokes the API through the stack's own grant. Its Studio and `/mcp` proxies reach `dfo-v2-ai`, which is public behind its bearer tokens (../ai/README.md, "Public endpoint").

Through `gcloud run services proxy`, `Origin` stays the local address while `Host` becomes the service's, so `refuseCrossOrigin` answers guest registration (`POST /api/guest`), the docs playground and Library writes 403 `cross_origin`. Search, datasets, downloads, shares, component pages and Studio turns do not run the site's own `refuseCrossOrigin`. The search page's `POST /v2/search/resolve` and a download's `POST /v2/datasets/{id}/versions` pass through the site's `/v2` gateway, which forwards the browser's `Origin`, and the API refuses a `/v2` POST from an `Origin` its `DFO_CORS_ORIGINS` does not list. ../apis/consumers.tfvars therefore lists this service's origin and the proxy's `http://localhost:8080` and `http://127.0.0.1:8080`, and `tests/v2.sh` fails while the versions or search switch is on and that list lacks the service's origin.

A visitor who owns components needs an identity, and this deployment issues none in the browser. `sign_in_providers = []` offers no account. Guest registration needs a Turnstile site key (`turnstile_site_key`) and a real key in `dfo-v2-website-turnstile-secret-key`, which holds a blank placeholder, and a request whose `Origin` is the service's own origin. Until a sign-in provider or Turnstile widget is supplied, Studio creates components with no owner, and the owner journeys (edit, withdraw and guest move) can only be tested with tokens signed by hand. The deletion of an account cannot be tested here, since the API takes it from the website alone, for a signed-in user.

## Website v2 switches

`website_v2` in env.auto.tfvars turns every switch on, following the mounts of ../apis/consumers.tfvars. `tests/v2.sh` fails when a switch is on and that overlay leaves off an API setting the switch needs.

| Switch                              | What it does                                                                                | What it needs                                                                                     |
| ----------------------------------- | ------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------- |
| `versions_enabled`                  | Moves downloads onto `POST /v2/datasets/{id}/versions` and opens the site's `/v2/*` gateway | The datasets and jobs mounts                                                                      |
| `search_enabled`                    | Moves the search page onto `POST /v2/search/resolve`                                        | `versions_enabled`, the search mount and `DFO_V2_ANSWER_SHARES`                                   |
| `studio_seed_enabled`               | Hands a v2 answer to Studio                                                                 | The search and datasets mounts with identity version 2                                            |
| `graph_enabled`                     | Reads graph nodes through `/v2`                                                             | The graph mount                                                                                   |
| `components_enabled`                | Serves published v2 components on share pages and embeds                                    | The components mount, and `versions_enabled` for file links                                       |
| `visitor_tokens_enabled`            | Signs visitor credentials for the gateway and Studio                                        | `token_signing_key_version`, `component_accounts_enabled`, and the matching public key on the API |
| `component_accounts_enabled`        | Moves a guest's components at sign-in and deletes an account's                              | Account authority on the API, with this service's account registered                              |
| `component_share_writes_enabled`    | Creates share pages from v2 components                                                      | `components_enabled`, `visitor_tokens_enabled`, `component_accounts_enabled` and component writes |
| `component_share_redirects_enabled` | Redirects a legacy share or embed to the component page it maps to                          | `components_enabled` and a stored component map. An unmapped link keeps its v1 page               |
| `download_citations_enabled`        | Cites a downloaded v2 version with the site's own first-party token                         | The signing key and component writes, since a citation is a component                             |

Without `DFO_V2_ANSWER_SHARES` the search page's Share button fails: the API refuses the create 400 `request_invalid`, and the site answers `POST /api/share` with 422 `share_refused`.

Pass `TF_VAR_token_signing_key_version` on every plan, the numeric version of `dfo-v2-token-signing-key` that holds the private JWK. The plan fails without it. Publish the key pair and apply ../apis first, then this root, then ../ai with its own switches on (../apis/README.md, "Order").

The deployer `dfo-website-deployer` pushes to the `dfo-website` repository this root creates, and the stack grants it the service, the migrate Job and the Library share check Job. The repository's cleanup policies (access.tf) keep the 10 most recent images and delete tagged images older than 30 days.

## Environment handoff

`scripts/handoff.sh` covers dev and production only, so set these by hand in the `v2` environment of `DevelopmentFinanceObservatory/website`, then check them with `gh variable list --repo DevelopmentFinanceObservatory/website --env v2`. The names are the ones dfo-website's `deploy/README.md` lists on its `v2` branch.

The `v2` deploy runs only once the repository variable `DEPLOY_V2` (a repository variable, outside the environment) is `true`. Set it after the environment holds the values below; until then a push to `v2` skips the deploy.

| GitHub name           | Kind   | Value                                                             | Source                                                        |
| --------------------- | ------ | ----------------------------------------------------------------- | ------------------------------------------------------------- |
| `WIF_PROVIDER`        | secret | the `website` entry of `consumer_workload_identity_providers`     | ../deploy-identity output                                     |
| `WIF_SA`              | secret | `dfo-website-deployer@v2-fin-observatory.iam.gserviceaccount.com` | ../deploy-identity output `consumer_service_accounts.website` |
| `REGION`              | var    | `northamerica-northeast1`                                         | `region` in env.auto.tfvars                                   |
| `PROJECT_ID`          | var    | `v2-fin-observatory`                                              | `project_id` in env.auto.tfvars                               |
| `AR_REPO`             | var    | `dfo-website`                                                     | this root's output `artifact_repository`                      |
| `SERVICE_WEBSITE`     | var    | `dfo-v2-website`                                                  | this root's output `service_name`                             |
| `MIGRATE_JOB_WEBSITE` | var    | `dfo-v2-website-migrate`                                          | this root's output `migrate_job_name`                         |

The v2 deploy workflow reads no `SHARE_MIGRATE_JOB_WEBSITE`, `LIBRARY_SHARE_CHECK_JOB_WEBSITE`, `CONVERSATION_ERASE_JOB_WEBSITE` or `EXPORT_JOB_WEBSITE`, so leave all four unset.

## Stored-reference collector

The Library share check Job, `dfo-v2-website-library-share-check`, exists here to run the website's part of an identity snapshot, `node dist/collect-identity-references.cjs`, as the website's runtime account with its database settings. The default Library check also receives the website switches for components and versions, and the same `LIVE_REFRESH_PRINCIPAL` secret as the service. Nothing schedules it and no deploy moves its image, so point it at the service's image before each run. The part goes under `website-identity-references/` in `v2-fin-observatory-datasets-working`, the one place the runtime account may create objects (reference_parts.tf). It cannot read, list, overwrite or delete them, and the bucket deletes each part after 30 days. dfo-apis' `deploy/README.md` gives `RELEASE` and `RUN`. Without `--args`, an execution runs the Library share check.

```sh
IMAGE=$(gcloud run services describe dfo-v2-website --region=northamerica-northeast1 --project=v2-fin-observatory --format='value(spec.template.spec.containers[0].image)')
gcloud run jobs update dfo-v2-website-library-share-check --region=northamerica-northeast1 --project=v2-fin-observatory --image="$IMAGE"
gcloud run jobs execute dfo-v2-website-library-share-check --region=northamerica-northeast1 --project=v2-fin-observatory --wait \
  --args="dist/collect-identity-references.cjs,--release,$RELEASE,--out,gs://v2-fin-observatory-datasets-working/website-identity-references/$RUN/website.jsonl"
```

## Checks

Run these without credentials:

```sh
terraform init -backend=false -lockfile=readonly
terraform validate
terraform test
bash tests/v2.sh
```

`tests/v2.sh` also fails unless `../apis/consumers.tfvars` lists the service's origin and turns on the API settings each website switch needs.

The tests mock Google resources. `tests/v2.sh` checks the mocked plan: the service is private, has no warm instance, its subnet sits in the v2 block, the only Jobs are migrate and the Library share check, nothing from the left-out files is planned, every v2 switch above is on, the runtime account has one grant each on the signing key and the API, no planned value names a dev or production resource, and the deployer's one registry grant is writer on `dfo-website`. `scripts/terraform-tests.test.sh` runs it in CI after the root's `terraform test`.
