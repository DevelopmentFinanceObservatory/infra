# apis — the DFO Search, Datasets and Graph APIs

One Cloud Run service, `dfo-dev-apis`, running the `dfo-apis` repo's image. It serves three APIs. The Search API resolves natural-language data requests against a Data Commons graph. The Datasets API serves dataset specs and artifacts, and this stack grants it the storage, database and private-network access it needs. The Graph API reads DCP (Data Commons Platform) directly and holds no persistence seam of its own, unlike Datasets.

The search engine also runs today as a passenger inside the Data Commons container in the `dcp` stack (see that stack's `dfo.tf`). This service is a second, independently-scaled place to reach it, not a replacement for that one.

The service is defined via the reusable `../../modules/cloud-run-service` module (see that module's README) — a dedicated runtime service account, scaling config, and env vars/secrets.

## Model credentials

The service reads `GEMINI_API_KEY` from the process environment. It warm-loads its Gemini client at startup, so a missing or invalid key fails the revision at startup. This stack wires that env var to the Secret Manager secret `var.gemini_api_key_secret_id` names. Dev sets `dfo-dev-apis-gemini-api-key` and prod `dfo-prod-apis-gemini-api-key`. Each Gemini caller has its own secret and key. Dev's service keys come from `dev-fin-observatory`, one each for this service, the search catalogue Job, the `ai` service and the DFO prototype app on the Data Commons service (`infra/stacks/dcp/dfo.tf`). The dfo-apis eval gate and personal experiments use keys from a separate evals AI Studio project. Every prod key comes from one AI Studio project, `gen-lang-client-0530528735`. Gemini rate limits and the budgets in `infra/stacks/foundation/budget.tf` apply per project, so the keys in a project share its quota and budget, and the billing export shows their spend as one line. Cloud Monitoring's `serviceruntime.googleapis.com/api/request_count`, grouped by `credential_id`, splits requests by key. Terraform does not manage that secret. This stack references it through a `data "google_secret_manager_secret"` source. The runtime service account is granted `roles/secretmanager.secretAccessor` scoped to only that one secret, plus each secret in `var.gemini_api_key_retained_secret_ids`. That list names secrets a previous revision of the service or the search catalogue Job still mounts, and both identities keep access to them so that revision can start instances and take rollback traffic. Dev lists `dfo-dev-gemini-api-key`, the key every dev caller shared before; empty the list once the rollback window passes. Prod leaves it empty.

## Graph and engine configuration

`SEARCH_GRAPH_BASE` and `SEARCH_ENGINE_MODEL` are declared as stack variables (see `variables.tf`) rather than inlined, so they're visible and overridable in one place.

`SEARCH_GRAPH_BASE` points at the `dfo-dev` Data Commons service, the same graph the Datasets variables below target. It sits behind no WAF, so `SEARCH_GRAPH_TOKEN` stays unset, and the service reaches it with the ID token "Caller authentication" describes. It carries the `sdg` namespace but none of ONE's own imports, so the query families that depend on those resolve to `no_data`.

Moving this to `datacommons.one.org` takes more than a new value. That graph blocks callers whose requests carry no browser user agent, and the engine's SDMX client sends none, so the development-finance family gets a 502 `upstream_error` there.

`SEARCH_ENGINE_MODEL` names a dated Gemini release. The `gemini-flash-lite-latest` alias floats, so the model behind a running revision can change with no image or revision to record it, and frozen evaluation baselines stop being reproducible.

dfo-apis reads the DC service's serving revision as its graph-generation cache token, so each ingestion, which restarts DCP onto a new revision, clears every graph-derived cache. `graph_generation_access.tf` grants the apis runtime service account and the datasets worker's `roles/run.viewer` on the DC service so each can read that revision through the Cloud Run Admin API, and `DFO_GRAPH_GENERATION_SERVICE` carries the service's full resource name on the apis service (`main.tf`) and the worker (`datasets_worker.tf`). All three read `var.datacommons_service_name`. The `datasets-maintenance` Job builds no graph cache and sets neither this variable nor `GOOGLE_CLOUD_PROJECT`; the worker and the apis service set `GOOGLE_CLOUD_PROJECT` so their log lines carry Cloud Logging's trace field.

The Datasets API reads its graph endpoint from `DATASETS_GRAPH_BASE_URL` and its SDMX endpoint from `DATASETS_SDMX_BASE_URL`, both pointed at the `dfo-dev` Data Commons service. Both carry the API root down to `/core/api`, since the Datasets API's clients append `/v2/node` and `/sdmx/v3/...` straight onto them. `SEARCH_GRAPH_BASE` takes a bare host instead, because the search client appends `/core/api/v2` itself. On the dev graph `POST /core/api/v2/node` answers 200 and `POST /v2/node` answers 405, so a value in the wrong shape fails every call. Collapsing the three variables into one breaks a client at whichever end loses its suffix.

The Graph API reads its DCP endpoint from `GRAPH_DCP_BASE_URL`, pointed at the same `dfo-dev` Data Commons service and carrying the same `/core/api` root as the two Datasets variables above, since `materialise.graph.LiveGraphReader` appends `/v2/node` and `/v2/observation` onto it the same way the Datasets clients append their own paths.

`DFO_CORS_ORIGINS` is a comma-separated browser-origin allowlist applied platform-wide across every surface this service mounts, set by `dfo_cors_origins`. Empty means no CORS headers are added outside the public paths, and a wildcard is never used. It is also the list the `/v2` POST routes check a request's `Origin` against. Dev lists its website's origin, `https://dfo-dev-website-staging-zms5lj4zhq-nn.a.run.app` (../website `website_url`), so scripts on that site can read this API's responses.

## Ownership split with the `dfo-apis` repo

This stack owns the service _definition_; the `dfo-apis` repo's CI owns the _image_, updating it with image-only `gcloud run services update` calls. The module's `lifecycle.ignore_changes` on the container image is what makes that work without every `apply` reverting to the bootstrap placeholder image (`gcr.io/cloudrun/hello`) — see the module README for details.

## Datasets API access

`datasets_access.tf` grants the runtime service account (`module.apis_service.runtime_service_account_email`) the access the Datasets API needs against storage and the database it does not own: `roles/storage.objectCreator` and `roles/storage.objectViewer` on both the working and pinned buckets, `roles/iam.serviceAccountTokenCreator` on itself for V4 signed URLs, `roles/cloudsql.client` and `roles/cloudsql.instanceUser` on the project, and a `CLOUD_IAM_SERVICE_ACCOUNT` Cloud SQL user on the shared Postgres instance. The buckets, the database, and the garbage-collection identity that can delete from the pinned bucket are declared in the `dcp` stack — storage and the database are unaffected by which service runs against them, but every one of these grants names _this_ stack's runtime identity, so it lives here.

`roles/cloudsql.client` and `roles/cloudsql.instanceUser` are project-scoped rather than narrower: the instance authorises per project (platform's `allowed_consumer_projects`), not per consumer, so there is no finer grain to grant them at while every stack here shares `dev-fin-observatory`.

The bucket names, the Cloud SQL instance name, and the instance connection name reach this stack as plain values in `env.auto.tfvars`, copied from the `dcp` and `platform` stacks' own outputs rather than read via `terraform_remote_state`, the same rationale those stacks record for their own cross-stack values, so a plan here never depends on either having applied.

`network.tf` gives the service the private network path those grants assume: an instantiation of `../../modules/consumer-psc-network` on `10.100.3.0/24` (see that module's README for the full range table), and direct VPC egress from the Cloud Run service onto that subnet, via the `cloud-run-service` module's `vpc_access` input (see that module's README).

A migration runner for the Datasets schema reads the runtime username from this stack's `datasets_runtime_db_user` output. The database name and the migrator password secret stay in the `dcp` stack's outputs, next to the database they describe.

`google_sql_provision_script.runtime_connect` in `datasets_access.tf` grants the runtime user CONNECT on the `datasets` and `presentation` databases. The `dcp` stack creates both and revokes PUBLIC's default CONNECT on each, and an explicit grant survives that revoke. The grant sits here, next to the role it names, so `dcp` applies before this stack on an empty project. The two database names come from `dcp`'s outputs through `env.auto.tfvars`.

**Orphaned Postgres role.** These grants replace ones on `dfo-dev-dc-srvs-sa`, the serving account the Data Commons stack module creates — see the `dcp` stack's `dfo.README.md` for the operator step that drops that role from the shared instance by hand.

## Datasets API environment

`DATASETS_ARTIFACT_BUCKET_WORKING` and `DATASETS_ARTIFACT_BUCKET_PINNED` read the same `env.auto.tfvars` values the bucket grants above target, so the bucket the app writes to and the bucket the runtime identity can write to stay the same one.

`DATASETS_GRAPH_TOKEN` is unset. The graph sits behind no WAF, so there is no WAF-skip secret to carry. `DATASETS_SYNC_CEILING_ROWS` is unset too, leaving the app's own default of 50000, which it republishes on `GET /api/datasets/capabilities` with a flag marking it provisional.

`DATASET_STORE_INSTANCE_CONNECTION_NAME` and `DATASET_STORE_RUNTIME_DB_USER` give the app its runtime database path. The connection name routes the session through the Cloud SQL Python Connector rather than plain TCP, and the connector mints an IAM access token for the runtime service account, so `DATASET_STORE_RUNTIME_DB_PASSWORD` stays unset and there is no password to store or rotate. The username reads `google_sql_user.datasets_runtime` directly, the same resource that creates the Postgres role, so the name the app logs in as and the role that exists on the instance are one value. `DATASET_STORE_DATABASE` stays unset, leaving the app's own default of `datasets`, the database the `dcp` stack creates.

The connector reaches `sqladmin.googleapis.com` over the service's ordinary egress. `PRIVATE_RANGES_ONLY` sends only RFC 1918 destinations down the PSC subnet, and the Admin API answers on a public address, so that call takes the same route the Gemini client already takes.

`datasets_migrate_job.tf` deliberately omits the connection name and reaches the PSC endpoint address over plain TCP instead. The migrator is a `BUILT_IN` password user, so the connector buys it nothing.

The surface mounts. `DFO_DATASETS_SURFACE` reads `"true"` (see `variables.tf`), so the app imports its datasets package at startup and reads all of these variables to build its live registry. `GET /api/datasets/healthz` answering 200 proves only that the surface mounted: that route is static, declared in `datasets_api/doors/meta.py` with no live dependency, so it answers 200 whether or not the database path works. The check that actually exercises the runtime user's grants on the `datasets` schema is the first real `/api/datasets/*` request that reaches Postgres.

The connector path itself works. A Cloud Run Job running `python -m dataset_store.smoke` as the runtime service account, on this stack's PSC subnet with the same egress setting the service uses, opened an IAM-authenticated session to the `datasets` database and ran `SELECT 1` inside a transaction. That covers the identity, the network route, and the grants. The serving revision itself has run none of it, and `SELECT 1` reads no table, so the runtime user's privileges on the `datasets` schema remain untested.

## Public site origin

`DFO_PUBLIC_SITE_URL` is the origin of the public website, which also proxies `/api/*` to this service. dfo-apis builds every download bundle link on it, and a service that builds the datasets or presentation settings refuses to start without it. `main.tf` sets it on the apis service, `datasets_worker.tf` on the worker and `datasets_maintenance_job.tf` on the maintenance Job, all from `local.datasets_site_env` in `main.tf`, which reads `var.dfo_public_site_url`. `env.auto.tfvars` sets it to the staging website's Cloud Run URL, the `website` stack's `staging_service_url` output. The migration jobs and the catalogue jobs never build those settings and do not carry it. `DFO_SITE_DATASET_LINKS` is `true` on all three, so bundles of a definition the website can replay print its `/data?spec=&v=` page. Both values enter every bundle's rendition token, so the three read one map and a render on the worker or the Job lands under the key the service reads. Apply this stack before rolling out a dfo-apis release that reads the variable.

## Graph API environment

The Graph surface reads DCP directly and holds no persistence seam of its own, so unlike Datasets it needs no bucket grants, no database access and no migration job.

`GRAPH_DCP_BASE_URL` (see "Graph and engine configuration" above for the URL shape) is the one variable its own lifespan requires once `DFO_GRAPH_SURFACE` is on, and there is no safe default for it. A revision carrying the flag on with this variable unset fails to serve any request at all, on any surface, not just `/api/graph/*`, because the lifespan runs before the first request lands. This stack always sets both together, so that failure mode does not arise here, but the two variables have to keep changing as a pair.

`GRAPH_DCP_TOKEN` is unset. It is the same WAF-skip secret Search's `SEARCH_GRAPH_TOKEN` and Datasets' `DATASETS_GRAPH_TOKEN` send to their own graph endpoints, and neither of those is set on this service: the graph sits behind no WAF, so there is no secret to carry.

The surface mounts. `DFO_GRAPH_SURFACE` reads `"true"` (see `variables.tf`), so the app mounts `GET /api/graph/healthz`, `POST /api/graph/resolve`, and `GET /api/graph/node/{dcid}` alongside Search and Datasets.

## Skills API environment

The Skills surface reads the same graph the Search surface reads, through Search's graph client and skills index, so it needs no bucket grants, database access, migration job, or variable beyond its flag. `DFO_SKILLS_SURFACE` reads `"true"` (see `variables.tf`), so the app mounts the Skills API at `/api/skills` alongside the other surfaces.

## Decisions on record

**`min_instances = 1`.** One warm instance avoids the user-visible wait while the engine loads its Gemini client. The idle instance incurs baseline billing.

**No startup probe.** The `cloud-run-service` module declares none because the bootstrap placeholder image (`gcr.io/cloudrun/hello`) serves no health path. A probe checking for it would fail the very first `apply`, before any real image exists. The real `dfo-apis` image serves `GET /api/search/healthz`; configuring a startup probe against that path requires the real image to be running, so it belongs in a later change when the image deployment workflow is in place.

**Caller authentication at Cloud Run IAM.** The service keeps the module's default `INGRESS_TRAFFIC_ALL`, since its callers reach it at the public `run.app` URL, and Cloud Run IAM decides which callers get through. See "Caller authentication" below.

## Caller authentication

Cloud Run IAM is the service's only identity boundary. Each `roles/run.invoker` grant on the service sits in the stack that owns the identity it names:

- `allow_unauthenticated`, set in this stack's `env.auto.tfvars`, grants it to `allUsers`. It is `false` in dfo-dev and dfo-prod, so the service refuses anonymous callers.
- The `invokers` object of the `<namespace>-apis-principals` secret (`dfo-dev-apis-principals` here, `dfo-prod-apis-principals` in prod) grants it to each member listed, as `google_cloud_run_v2_service_iam_member.apis_invoker` in `main.tf`, and `roles/run.viewer` as `apis_viewer`, which `gcloud run services proxy` needs to read the service first. It holds the people and groups no stack owns, as `user:` and `group:` members only, so no address sits in this repository. See "Adding a developer" below.
- The `website` and `ai` stacks grant it to their own runtime service accounts, as `google_cloud_run_v2_service_iam_member.website_apis_invoker` in `infra/stacks/website/main.tf` and `google_cloud_run_v2_service_iam_member.ai_apis_invoker` in `infra/stacks/ai/main.tf`. Each names this service through its `apis_service_name` variable, copied from this stack's `service_name` output. `apply.yml` applies this stack first, so the service exists before either grant, and this stack names no account another stack creates.
- `main.tf` grants it to `dfo-apis-deployer`, the identity dfo-apis's deploy workflow runs as, as `apis_deployer_invoker`, so the workflow can call the new revision once it serves and start the skills index and Graph schema builds that a revision with no request in flight leaves stalled under CPU throttling. `apis_deployer_self_id_token` gives the deployer `roles/iam.serviceAccountOpenIdTokenCreator` on itself, which the IAM Credentials `generateIdToken` call needs when the workflow's credentials are the deployer's own. Until both apply, the workflow's warm step answers 403 and the deploy goes on with a warning.
- In dfo-dev, `eval_reader.tf` grants it to `dfo-dev-apis-eval-reader`, `eval_nightly.tf` to `dfo-dev-apis-eval-nightly` and `sdk_e2e.tf` to `dfo-dev-sdk-e2e`, each by resource reference. The first serves the apis repository's eval jobs. The second serves its nightly eval ("Search eval nightly" below). The third serves the sdk repository's end-to-end workflow, and only a run on that repository's `refs/heads/main` can mint it, matched on `attribute.repo_ref`. The sdk repository has an entry in the `foundation` stack's `github_repositories` so the shared pool admits its tokens, and `dfo_sdk_repository_id` here copies that entry's id.

A caller authenticates with a Google ID token minted as one of those identities, with the service URL it calls as the audience (origin only, no path), sent as `X-Serverless-Authorization: Bearer <token>`. Cloud Run checks that header in preference to `Authorization` and strips the signature before the container sees it, so it never collides with the `Authorization` header the website proxy passes through or the ai bearer. Cloud Run refuses a request without a valid token from a granted identity.

Publish, pin and the refresh routes also check the caller. While `DATASETS_PRINCIPAL_SOURCE` is `secret`, as it is here, they compare an `x-dfo-principal` value (the three principal sections below). While it is `account` they read the account from a second copy of the ID token in `x-dfo-service-token` ("Workload grants" below). A direct caller needs that proof as well. Public users keep anonymous dataset creation through the website's `/api/v1/datasets` proxy, which the edge rate-limits in prod. `DFO_CORS_ORIGINS` applies platform-wide, so an origin allowlisted for Search also reaches the write doors.

The Data Commons service is a second service callers reach. `dcp_access.tf` grants `roles/run.invoker` on it to the apis runtime account, the datasets worker, the origin catalogue, graph release and search catalogue jobs, and the Data Commons workshop backend ("Data Commons workshop backend" below). In dfo-dev, `eval_reader.tf` grants it to `dfo-dev-apis-eval-reader` and `eval_nightly.tf` to `dfo-dev-apis-eval-nightly`. Neither environment's DC service grants `allUsers`, so a caller without one of these grants gets 403.

The website and ai services mint tokens from the metadata server as their runtime accounts. In dfo-dev the apis repository's eval jobs mint them as `dfo-dev-apis-eval-reader` from the workflow's WIF credentials, and the sdk repository's end-to-end workflow mints them as `dfo-dev-sdk-e2e`. The Data Commons prototype calls the website's proxy and holds no grant on this service.

To add a caller, grant `roles/run.invoker` on this service in the caller's own stack, or add a person or group to the `invokers` object of the apis principals secret. Cloud Run refuses a caller with no token or no grant before the app logs the request, so find those callers in the 401 and 403 lines of the `run.googleapis.com/requests` log. The apis service logs each admitted request as `dfo_platform.request` with `caller_token_present`, the unverified `email` and `aud` of the token, and the user agent, which shows the identity an admitted caller used.

A developer reaches dfo-dev through a local proxy that attaches their own token, with a project role that carries `run.routes.invoke`, such as `roles/editor`, or with an `invokers` grant, and points local base URLs at `http://localhost:8083`:

```bash
gcloud run services proxy dfo-dev-apis --region northamerica-northeast1 --project dev-fin-observatory --port 8083
```

A script run from a laptop against either service, such as `scripts/backfill-card-refs.ts` in the website repository or `python -m harness.recipe_backfill` in the ai repository, reaches it only through `gcloud run services proxy`, with its base URL set to `http://localhost:8083`, because plain clients send no token.

If `allow_unauthenticated = false` cuts off a caller, restore public access by hand:

```bash
gcloud run services add-iam-policy-binding dfo-dev-apis --region northamerica-northeast1 --project dev-fin-observatory --member=allUsers --role=roles/run.invoker
```

The stack's IAM grants are additive `google_cloud_run_v2_service_iam_member` resources, so the next apply neither removes the manual binding nor reports it, and Terraform cannot see an `allUsers` binding made by hand. Remove it with `remove-iam-policy-binding` and the same arguments once the caller is fixed. The removal takes about two minutes to take effect. Setting `allow_unauthenticated = true` in `env.auto.tfvars` instead makes Terraform own the binding. "Caller authentication" in `infra/dfo-prod/apis/README.md` gives the prod command.

### Adding a developer

A developer without a project role that carries `run.routes.invoke` needs an entry in the `invokers` object. The object takes `user:` and `group:` members only, because it grants people who reach the service through the proxy. A service account, workload identity principal or domain that calls the service gets its own grant in the stack that owns it. Label each entry by role, such as `dev-1` or `devs`, since labels appear in plan output and public plan comments:

```json
{
  "eval_runs_viewers": {},
  "invokers": {
    "dev-1": "user:dev1@example.org",
    "devs": "group:devs@example.org"
  }
}
```

Add the entry with `scripts/bootstrap-principals.sh edit dev-fin-observatory dfo-dev-apis-principals`, then dispatch the apply with `--ref dev` and `stack=apis`, as "Writing the secret" in [`infra/modules/principals-secret/README.md`](../../modules/principals-secret/README.md) describes. The same page states the rules the secret must meet. The apply grants each member `roles/run.invoker` and `roles/run.viewer` on the service, and the developer then runs the proxy.

## APIs

`network.tf` declares one `google_project_service`, for `dns.googleapis.com`. The `consumer-psc-network` module's private zone and record set need it, and nothing else in this repo enables it. `run.googleapis.com`, `iam.googleapis.com`, and `secretmanager.googleapis.com` are already enabled project-wide by the `foundation` and `dcp` stacks. `compute.googleapis.com`, which `network.tf`'s VPC, subnet, address, and forwarding rule resources need, is already enabled project-wide by the `dcp` and `website` stacks.

## Datasets first-party principal

`datasets_first_party_principal.tf` generates the shared bearer value the Datasets publish door compares the `x-dfo-principal` header against (`datasets_api.doors.publish`), stores it as `dfo-dev-datasets-first-party-principal`, and mounts it on this service as `DATASETS_FIRST_PARTY_PRINCIPAL`. Unset, the door reads an empty allowlist and refuses every caller regardless of header, so this mount is what lets presentation-mcp's publish call succeed instead of drawing a `403 publish_not_permitted`. The pin door reads a separate value — see "Datasets pin principal" below.

This value is a second check behind Cloud Run IAM. Only a caller holding an invoker grant can send it to publish. See "Caller authentication" above.

Humans who need to read the value directly are granted read on this one secret through `var.datasets_first_party_principal_readers`; empty by default, since the `apis` and `ai` services carry it between themselves through their own `secret_env_vars` grants and no human needs it yet. Rotation is bumping `datasets_first_party_principal_version` in `datasets_first_party_principal.tf`: the replacement version is created before the old one is destroyed, and this stack's own mount pins the version number rather than `latest`, so the same apply rolls a revision onto the new value here. The `ai` stack's mount reads `latest` instead (see that stack's README), so rotating here deletes the old version once the new one exists, but does not by itself reach that stack's running instances — they keep whatever value they read at startup until that stack's own next apply and rollout rolls a new revision.

## Datasets pin principal

`datasets_pin_principal.tf` generates a second shared bearer value the Datasets pin door compares the same `x-dfo-principal` header against (`datasets_api.doors.pin`), stores it as `dfo-dev-datasets-pin-principal`, and mounts it on this service as `DATASETS_PIN_FIRST_PARTY_PRINCIPAL`. It is a distinct value from the publish principal above, not a second reader of it: a pin has no unpin route, so a caller who reaches it commits a dataset artifact permanently, a narrower but more consequential grant than publish's, and the two doors' allowlists rotate independently.

Its only consumer is `dfo-dev-website-staging` (the `website` stack), which sends this value server-side on its own pin call when a visitor creates a share; see that stack's README for how `DFO_PRINCIPAL` reaches it and the exposure that follows from the website's own `allow_unauthenticated` setting.

This value is a second check behind Cloud Run IAM, as the publish principal above is. Only a caller holding an invoker grant can send it to pin.

Humans who need to read the value directly are granted read on this one secret through `var.datasets_pin_principal_readers`; empty by default. Rotation is bumping `datasets_pin_principal_version` in `datasets_pin_principal.tf`: the replacement version is created before the old one is destroyed, and this stack's own mount pins the version number rather than `latest`, so the same apply rolls a revision onto the new value here. The `website` stack's mount reads `latest` instead, since it does not own the version resource; see that stack's README for what rolling a new website revision after a rotation requires.

## Live-refresh principal

`live_refresh_principal.tf` generates the shared bearer value that gates the routes a live Studio share calls each time it opens: `POST /api/datasets/frames/refresh` and the Presentation render routes (`POST /api/presentation/components/{component_id}/revisions/{revision}/render` and its `/render/data` export), which compare the `x-dfo-principal` header against it. It stores the value as `dfo-dev-live-refresh-principal` and mounts it on this service as `LIVE_REFRESH_PRINCIPAL`. Unset or empty, every one of those routes refuses. It is distinct from both datasets principals above, because the refresh routes rebuild frames and render cards without publishing or pinning, and the allowlists rotate independently.

Its consumers are `dfo-dev-ai` (the `ai` stack, where it gates `POST /api/studio/refresh`) and `dfo-dev-website-staging` (the `website` stack, which sends it server-side on the refresh and render calls); see those stacks' READMEs. Apply this stack first. The other two read the secret by id, and a revision that mounts a missing secret fails to start.

This value is a second check behind Cloud Run IAM, as the principals above are. Only a caller holding an invoker grant can send it to the refresh routes.

Humans who need to read the value directly are granted read on this one secret through `var.live_refresh_principal_readers`; empty by default. Rotation is a bump of `live_refresh_principal_version` in `live_refresh_principal.tf`. The replacement version is created before the old one is destroyed, and this stack's own mount pins the version number, so the same apply rolls a revision onto the new value here. The `ai` and `website` stacks' mounts read `latest`, since they do not own the version resource. Their READMEs say what rolling a new revision after a rotation requires.

## Caller principal

`caller_principal.tf` generates the shared value that lets this service trust the `x-dfo-caller` header. The website and `dfo-dev-ai` send it as `x-dfo-caller-principal` beside that header, and `dfo_platform.caller.resolve_caller` names the caller by `x-dfo-caller` only when the two match, so the pin door and the per-caller allowances count each website visitor or `/mcp` client on its own. It stores the value as `dfo-dev-caller-principal` and mounts it on this service as `DFO_CALLER_PRINCIPAL`. A route that names its caller to spend an allowance refuses 503 `CallerUnresolved` when a request carries an `x-dfo-caller-principal` that does not match `DFO_CALLER_PRINCIPAL`, or carries one while that setting is unset. It is distinct from the three principals above, because it grants no route by itself, only trust in a caller name, and the allowlists rotate independently.

Its consumers are `dfo-dev-ai` and `dfo-dev-website-staging`, which mount it as `DFO_CALLER_PRINCIPAL`; see those stacks' READMEs. Apply this stack first, for the reason the live-refresh principal gives. A caller holding an invoker grant who learns the value can name itself as any visitor and spend that visitor's allowances.

Readers, rotation and the `latest` mounts in `ai` and `website` work as for the live-refresh principal, through `var.caller_principal_readers` and a bump of `caller_principal_version` in `caller_principal.tf`. After a rotation, `dfo-dev-ai` and `dfo-dev-website-staging` instances that started before it keep the old value, and their allowance-spending writes, such as share creates, answer 503 until a new revision replaces them; their READMEs give the commands that roll one.

## Caller HMAC key

`caller_hmac_key.tf` generates the key that names a client by a keyed digest of its address, stores it as `dfo-dev-caller-hmac-key`, and mounts it on this service as `DFO_CALLER_HMAC_KEY`, pinned to its version. The website mounts the same secret as `CALLER_HMAC_KEY` and sends the digest as `x-dfo-caller`, so this service and the website name a client by one digest. The digest is the `ip:` caller in the combined MCP server's request log lines, the frame `writer` data-mcp and analysis-mcp record, and the key of each per-caller allowance here. This stack owns the key because it applies before `website`.

The key moved here from the `website` stack, whose `dfo-dev-website-staging-caller-hmac-key` that move destroyed. The new key is a fresh value, so every visitor's `ip:` caller id changed once on that apply, and allowance rows keyed by the old digest stopped matching anyone.

Rotation changes every visitor's caller id the same way. Bump `caller_hmac_key_version` in `caller_hmac_key.tf`. This stack's pinned mount rolls `dfo-dev-apis` onto the new key in the same apply. The website's mount reads `latest`, so it keeps the old key until a new revision: run a `dfo-website` deploy of the `staging` branch, or `gcloud run services update dfo-dev-website-staging --region northamerica-northeast1 --update-labels=caller-hmac-key-rotated=<n>`. Until then the two services name the same visitor by different digests. Humans who need the value read it through `var.caller_hmac_key_readers`, empty by default.

## Search query HMAC key

`search_query_hmac_key.tf` generates a key, stores it as `dfo-dev-search-query-hmac-key`, and mounts it on this service as `SEARCH_QUERY_HMAC_KEY`, pinned to its version. dfo-apis keys the `query_hmac` field of the search `resolve` log line with it, so repeats of a query count within a deployment and guessing a query from the logs needs the key. Only this service reads it, and no human reader grant exists. Rotation is a bump of `search_query_hmac_key_version` in `search_query_hmac_key.tf`; the pinned mount rolls `dfo-dev-apis` onto the new key in the same apply, and repeat counts break across the rotation.

## Share import principal

`share_import_principal.tf` generates the shared bearer value that gates `PUT /api/presentation/shares/{share_id}/import`, which compares the `x-dfo-principal` header against it. It stores the value as `dfo-dev-share-import-principal` and mounts it on this service as `PRESENTATION_SHARE_IMPORT_PRINCIPAL`, pinned to its version. Unset or empty, the route refuses every caller. It is distinct from every other principal here, because the route creates shares under ids and creation times the caller chooses and spends no allowance.

Its only consumer is the `website` stack's share migration Job, `dfo-dev-website-staging-share-migrate`, which reads it as `PRESENTATION_SHARE_IMPORT_PRINCIPAL` through `var.share_import_principal_secret_id`; see that stack's README. Apply this stack first, since the website stack grants the Job read on the secret. A caller holding an invoker grant who learns the value can create shares. No human reader grant exists. Rotation is a bump of `share_import_principal_version` in `share_import_principal.tf`.

The route, this secret and the website Job are removed once prod's shares are migrated.

## Verify principal

`verify_principal.tf` generates the shared bearer value that holds dfo-apis' `verify` grant, stores it as `dfo-dev-verify-principal`, and mounts it on this service as `VERIFY_PRINCIPAL`, pinned to its version. The grant opens two routes, which compare the `x-dfo-principal` header against it: `POST /api/datasets/analysis` with `verify` set, which recomputes a stored analysis frame and stores nothing, and `GET /api/presentation/share-sample`, which lists a random sample of shares. Unset or empty, both refuse every caller with `verify_not_permitted`. It is distinct from every other principal here, because it opens no other route and the share sample names share ids.

Its only consumer is the prod telemetry stack's replay Job, `dfo-prod-analytics-replay`, which reads `dfo-prod-verify-principal` by id as `VERIFY_PRINCIPAL` and holds `roles/run.invoker` on `dfo-prod-apis` (`infra/dfo-prod/telemetry/README.md`, "Analytics jobs"). Dev has no telemetry stack, so nothing reads the dev value. Apply this stack first, since the telemetry stack grants the Job read on the secret. A caller holding an invoker grant who learns the value can recompute stored frames and list share ids. No human reader grant exists. Rotation is a bump of `verify_principal_version` in `verify_principal.tf`; the replay Job reads `latest` when each execution starts, so its next run takes the new value. A rotation during the replay Job's Monday 06:00 UTC run, which lasts up to an hour, fails that run, so rotate outside it.

## Origin catalogue

`origin_catalogue.tf` declares the catalogue's own bucket (`dfo-dev-origin-catalogue-<project>`), a Cloud Run Job (`dfo-dev-origin-catalogue`) running `python -m dfo_data_tools.indexes.origin_catalogue.build.job` from the dfo-apis image, a Cloud Scheduler trigger (`dfo-dev-origin-catalogue-tick`) every 15 minutes, and an alert policy for a stale publish, a failed execution, or a job that stopped running. The job builds the table of every provenance (DFO, base Data Commons and the UN System Data Commons) with its variables and topics, publishes each build under `format-<n>/versions/<build id>/`, and moves `format-<n>/current.json` to point at it last. The operator page is `deploy/origin-catalogue.md` in dfo-apis.

A second Job, `dfo-dev-origin-catalogue-candidate`, runs the same definition (`local.origin_catalogue_job`) as the same service account, with no Scheduler trigger and no alerting. dfo-apis's deploy points it at the new image and runs a verify, a build and a verify execution before traffic moves, so a new catalogue format is built and checked on the image that will serve it while the scheduled Job stays on the serving image. The deploy moves the scheduled Job to the new image after the traffic move. The deploy account holds `roles/run.developer` on both Jobs. The alert filters match the scheduled Job's exact name, so a candidate execution neither fires an alert nor counts as a heartbeat.

The job runs as `dfo-dev-origin-catalogue-job`, which holds `roles/bigquery.jobUser`, `roles/bigquery.connectionUser` on the Spanner connection, `roles/spanner.databaseReader` on the database and `roles/spanner.viewer` on the instance, the grants `EXTERNAL_QUERY` against Spanner needs as the caller. It holds no `roles/bigquery.readSessionUser`, because the job pages query results through `jobs.getQueryResults`, opens no BigQuery Storage read session, and its image does not install `google-cloud-bigquery-storage`. It has `roles/storage.objectUser` on its own bucket. The Scheduler runs as `dfo-dev-origin-cat-scheduler`, which holds `roles/run.invoker` on `dfo-dev-origin-catalogue` alone.

The task timeout is 7200 seconds and must equal `_MAX_RUN_SECONDS` in `origin_catalogue.job`, because a lease lapses after that long. A run that rebuilds the base tables (a registry edit, a new ISO week, or an image that changes `origin_catalogue`'s enumeration code) takes about 11 minutes on the dev graph, and an ingestion carries them forward and publishes in minutes. A run whose identity is already published, or which another run leased, exits in seconds. The Job has no retries. The Scheduler polls every 15 minutes and the lease keeps overlapping executions from both building. The Job has 1 CPU and 2 GiB. A full build against the dev graph peaks at about 560 MiB resident over 11 minutes, and the run waits on mixer round trips more than on compute.

When `graph_publish_documents` is on, both catalogue jobs get 4 GiB to open the current release and prepare documents. The catalogue keeps its two-hour build lease. It takes the separate graph release lease for at most 15 minutes near publication, checks ownership and time remaining before committing, and defers publication on contention or a moving mixer. A first publication can wait up to five minutes for those conditions to clear.

The Job reads the mixer at `DATASETS_GRAPH_BASE_URL` and the UN System Data Commons at `UN_GRAPH_BASE_URL` over the default route. `DATASETS_GRAPH_TOKEN` is unset for the reason given under Datasets API environment. `var.un_graph_base_url` sets `UN_GRAPH_BASE_URL` on the Job, the apis service and the datasets worker alike, the one name dfo-apis reads for the UN deployment, because a build records UN rows and the places the UN front door refuses from the deployment it read.

Two alert policies watch the job. The first has three conditions. The job logs `origin_catalogue_publish_stale` when an identity has gone unpublished for more than one cycle, including while `IngestionLock` holds it off, and when the published build is older than a week plus one run and one cycle. The stale condition sums that log metric over 15 minutes. The failed-execution condition reads Cloud Run's `completed_execution_count` for `result="failed"`, which a refusal, a failed read or an OOM kill produces. Every run that exits 0 logs `origin_catalogue_job_heartbeat` last, with the published build and its age. The second policy, which auto-closes after a week, fires when no heartbeat arrives for 9000 seconds. Each 15-minute execution is its own run, and one that finds the build lease held returns and heartbeats. The window exceeds the 7200-second timeout plus one cycle, so one hung or timed-out build cannot open the alert on its own. A Scheduler that stops starting the job logs nothing and fails nothing, so only the heartbeat's absence shows it. Pausing the Scheduler opens that incident once heartbeats have started. The first policy auto-closes after an hour. The third condition fires when a build reuses the published UN tables after a failed UN read (`origin_catalogue_job_un_carried_forward` or `origin_catalogue_job_un_retry_failed`) twice in 6 hours, since those builds publish and exit 0. Its incident closes up to 6 hours after the UN read recovers.

`ORIGIN_CATALOGUE_URI` is set on the apis service (`main.tf`) and the datasets worker (`datasets_worker.tf`), and both runtime accounts hold `roles/storage.objectViewer` on the bucket. Both raise at startup when no published catalogue loads.

## Graph release

`graph_release.tf` declares the builder's own bucket (`dfo-dev-graph-release-<project>`), a Cloud Run Job (`dfo-dev-graph-release`) running `python -m dfo_data_tools.release.jobs.job` from the dfo-apis image, a Cloud Scheduler trigger (`dfo-dev-graph-release-tick`) every 10 minutes (`graph_release_schedule`), and five alert policies. The job reads the Data Commons Spanner database, gates the result, and publishes an immutable release of the platform tables and DFO parts to the bucket, moving one pointer last. The job account holds `roles/spanner.databaseReader` on the database, `roles/run.viewer` on the Data Commons service, `roles/storage.objectUser` on the bucket. The apis runtime and datasets worker accounts hold `roles/storage.objectViewer` on the bucket.

`graph_release_enabled` defaults to false, which creates the Scheduler trigger paused and the alert policies disabled. Apply the stack with it off, deploy the dfo-apis image that carries `graph_release.job`, then set it true. The task timeout is 1800 seconds, equal to the job's lease ttl, and the Job has 2 CPU, 8 GiB and no retries.

### Rehearse warm startup without moving traffic

Apply this stack with `warm_before_ready` and `graph_publish_documents` off first. This grants the planner permission to list each bucket and read the publication pointers. Verify the bindings before proposing the next change. Deploy the new API and both producers, publish both inputs and enable `graph_release_serving`, `graph_release_coverage` and `search_measurement`. Verify that the service and the release job use the candidate digest. Start with 100% of traffic following the latest ready revision and no overlapping deployments or applies. Record the current revision, traffic, digest, probe, environment and CPU settings.

Apply `graph_publish_documents` alone. Wait for older release, scheduled catalogue and candidate executions to finish. Run the following in Bash with the environment's project, region, release job and service names. The first execution verifies the configured reader formats against the actual image now that publication is enabled. Stop if either execution fails.

```bash
scope=(--region="$REGION" --project="$PROJECT_ID")
gcloud run jobs execute "$JOB_GRAPH_RELEASE" "${scope[@]}" --wait \
  --args=-m,dfo_data_tools.release.jobs.verify
gcloud run jobs execute "$JOB_GRAPH_RELEASE" "${scope[@]}" --wait \
  --args=-m,dfo_apis.graph.doors.release_documents,--current
```

With the same image, stage the proposed configuration. The service's existing `DFO_STARTUP_TIMINGS` comes from `search_measurement`. Keep traffic pinned to the prior serving revision.

```bash
gcloud run services update "$SERVICE_APIS" "${scope[@]}" --no-traffic \
  --update-env-vars=DFO_WARM_BEFORE_READY=true,DFO_WARM_COLD_FALLBACK=true \
  --no-cpu-throttling \
  --startup-probe=httpGet.path=/readyz,httpGet.port=8080,periodSeconds=2,timeoutSeconds=2,failureThreshold=120
gcloud run services describe "$SERVICE_APIS" "${scope[@]}" \
  --format='yaml(status.latestCreatedRevisionName,status.latestReadyRevisionName,status.traffic)'
```

Check the new revision's digest, readiness and zero traffic. Measure elapsed time from revision creation through Ready, including provisioning. Inspect `apis_surface_started` for each surface. A Graph or skills warmup warning means the probe succeeded without exercising a warm load. Resolve it and repeat. Check slow starts and memory before proceeding. A failed or slow rehearsal is a reason to leave warm startup disabled.

After success or failure restore the previous template with no traffic to the rehearsal. For the standard cold configuration with both warm flags absent and CPU throttling enabled, use the following command. If the recorded settings differ, restore those settings instead.

```bash
gcloud run services update "$SERVICE_APIS" "${scope[@]}" --no-traffic \
  --remove-env-vars=DFO_WARM_BEFORE_READY,DFO_WARM_COLD_FALLBACK \
  --cpu-throttling \
  --startup-probe=tcpSocket.port=8080,timeoutSeconds=240,periodSeconds=240,failureThreshold=1
```

Verify the restored latest revision is ready with the recorded image and cold configuration before returning traffic to latest with `gcloud run services update-traffic "$SERVICE_APIS" "${scope[@]}" --to-latest`. If verification fails, leave traffic pinned to the original healthy revision. Discard earlier Terraform plans.

Only after a successful rehearsal with margin below 240 seconds, set `warm_start_sample_seconds` to the slowest observed start and enable `warm_before_ready` in a fresh plan. Both manifests are required while publishing. Terraform reads the publisher’s pair reference under `graph-documents-v1/refs/` and checks the named object on activation and warns if the pair disappears later. The planner needs permission to read both pointers and list the matching objects. Missing or mismatched documents can cause cold startup and temporary schema-building 503s. The service logs invalid cache payloads and starts cold. It still requires its configured release and catalogue. A saved activation records the preflight only. Even after an interrupted deployment, subsequent plans warn on document drift. Disable and re-enable warm startup to require a new preflight.

CI owns the service image. For a format change disable warm startup and document publishing, deploy the compatible producers, update `graph_reader_formats` in the environment inputs and repeat this procedure including verification. To roll back, disable warm startup before disabling publishing or restoring an older image.

### Graph release monitoring

A gate finding ends the builder's tick `gate_failed`, and later ticks with the same inputs skip the build and end `inputs_failed`. Both exit 0, so Cloud Run shows every execution as succeeded. The gate condition of `graph_release_stale` counts both outcomes over an hour, so one incident stays open across rebuilds and closes an hour after the last blocked tick. `graph_release_no_progress` fires when no tick has ended `inputs_built`, `published` or `release_unchanged` for 6 hours. It covers the states that log no other signal, such as a held pointer or an import that never completes.

The apis service and the datasets worker load the release in process and log two events that neither stops the service. `graph_release_refused` is logged at `ERROR`, once per release id, when an instance declines a release it cannot serve and keeps the one it holds. `graph_release_recheck_failed` is logged at `WARNING` on every failed or skipped recheck of the pointer, about once a minute per instance while it fails. Two log metrics count them across both services, and one policy, `graph_release_serving`, watches both. The refused condition fires on any occurrence. The recheck condition fires when the metric stays above zero for 10 minutes. A separate policy, `graph_release_memory`, fires when the p99 of Cloud Run's `container/memory/utilizations` over 5 minutes exceeds 80% on either service, since a swap holds the serving release and the incoming one in memory together. A fifth policy, `graph_release_blind_spots`, is a notice. The builder's `graph_release_published` line carries `blind_spots.shared` and `blind_spots.unread`, counts of variables outside the release in its own families. A release with either above zero still publishes and serves, so a log metric counts those publishes and the policy fires on any occurrence. Its documentation text says that serving may miss members if the origin catalogue does not list them, and points to `deploy/graph-release.md` step 6 in dfo-apis.

Every graph release policy is disabled while `graph_release_enabled` is false. Incidents auto-close after an hour, except those of the not-running and no-progress policies, which auto-close after 7 days.

The apis service has 4 GiB of memory for the coverage index and its temporary reload copies.

## Search catalogue

`search_catalogue.tf` declares the catalogue's own bucket (`dfo-dev-search-catalogue-<project>`), a Cloud Run Job (`dfo-dev-search-catalogue`) running `python -m search.catalogue.job` from the dfo-apis image, and alert policies for a failed execution and a dropped example. The job runs each example sentence in dfo-apis's `search/catalogue/examples.toml` through the search engine in-process, keeps the ones that answer with data, counts publishers, countries and aid, publishes each build under `format-<n>/versions/<build id>/`, and moves `format-<n>/current.json` to point at it last. The apis service serves the published build at `GET /api/search/catalogue`.

The build key is the origin catalogue build, the graph release id (while `graph_release_coverage` is true), `DFO_BUILD_COMMIT` and a digest of the examples file. A run whose key is already published exits in seconds without loading either artifact, so the job rebuilds only after one of the two artifacts publishes or a deploy moves the image.

The graph release builder starts the job after each publish, and the dfo-apis deploy workflow runs it after each deploy. `search_catalogue_tick`, true by default, adds a Cloud Scheduler trigger (`dfo-dev-search-catalogue-tick`) every 15 minutes, its trigger account and the heartbeat alert. Dev and prod set it false: a start that meets a running build waits for its lease, so no trigger is lost, and without the tick a quiet hour would open the heartbeat alert. Terraform refuses false unless `graph_release_enabled` is true. A build makes about 30 Gemini and graph calls, takes about 90 seconds and peaks near 1.2 GB resident.

The job runs as `dfo-dev-search-catalogue-job`, which holds `roles/storage.objectUser` on its own bucket, `roles/storage.objectViewer` on the origin catalogue bucket, and `roles/secretmanager.secretAccessor` on the secret `var.search_catalogue_gemini_api_key_secret_id` names, the job's own `dfo-dev-search-catalogue-gemini-api-key` in dev and `dfo-prod-search-catalogue-gemini-api-key` in prod. It reads the graph at `SEARCH_GRAPH_BASE` with an ID token and the UN System Data Commons at `UN_GRAPH_BASE_URL` anonymously, both over the default route, with the engine settings the apis service gets from `main.tf`. The resolvekit cache and `DFO_BUILD_COMMIT` come from the image. While the tick exists, its Scheduler runs as `dfo-dev-search-cat-scheduler`, which holds `roles/run.invoker` on this one Job. The apis runtime account holds `roles/storage.objectViewer` on the bucket, and `main.tf` sets `SEARCH_CATALOGUE_URI` on the service.

The task timeout is 1800 seconds and equals `_MAX_RUN_SECONDS` in `search.catalogue.job`, which the job also uses as the grace before pruning old builds. The lease lapses `LEASE_TTL_SECONDS` (600) after it is taken, and a run that meets a held lease waits up to one lease for it, so the timeout leaves a waiting run time to load, build and publish. The Job has no retries: a failed build waits for the next publish, deploy or tick. It has 1 CPU and 4 GiB, the apis service's limits, because it loads the same coverage index and origin catalogue.

Three alert policies watch the job. The job logs `search_catalogue_job_failed` or `search_catalogue_job_refused` at `ERROR` and exits 1, so the first policy reads Cloud Run's `completed_execution_count` for `result="failed"`, which also catches an import error, an OOM kill or a timeout that never logs. A refused build publishes nothing and the last published build keeps serving. The second policy sums `search_catalogue_line_dropped` over 15 minutes. The job logs it at `WARNING` for each example that fails its presence check or an engine run, and still publishes and exits 0 when at least five examples pass. Every run that exits 0 logs `search_catalogue_job_heartbeat` last. While `search_catalogue_tick` is true, a log metric counts it and a third policy, which auto-closes after a week, fires when no heartbeat arrives for 3600 seconds, longer than the timeout plus one cycle. The first two auto-close after an hour.

## Data Commons workshop backend

`dc_workshop.tf` declares the identity and secrets for the Data Commons workshop backend, the Cloud Run service `dc-workshop-backend`, deployed by hand with `just deploy-backend` from the `DevelopmentFinanceObservatory/dc-workshop` repository and outside Terraform. The backend runs as `dfo-dev-dc-workshop`, which holds `roles/run.invoker` on the Data Commons service (`dcp_access.tf`) and `roles/secretmanager.secretAccessor` on its three secrets: `dfo-dev-dc-workshop-passcode`, `dfo-dev-dc-workshop-dfo-api-key` and `dfo-dev-dc-workshop-gemini-api-key`. Gemini sets request and token limits per Google Cloud project, so the key's project sets the workshop's quota: a key from a project the workshop alone uses bounds its spend, with limits set on that project's Generative Language API quotas page in the Google Cloud console, and a key from a shared project shares that project's quota. The backend's images push to the `dc-workshop` Artifact Registry repository, which `dc_workshop.tf` also creates. It holds no project-level role. The stack creates all three secrets with no version, so a project owner adds each value with `gcloud secrets versions add <secret> --data-file=-` before the backend's first deploy. The outputs `dc_workshop_service_account_email`, `dc_workshop_passcode_secret_id`, `dc_workshop_dfo_api_key_secret_id` and `dc_workshop_gemini_api_key_secret_id` give the names the deploy command needs.

## Eval runs

`eval_runs.tf` declares the bucket that holds the DFO evals' run records and results page (`dfo-dev-eval-runs-<project>`), with public access prevention enforced and no lifecycle rule, since the records are kept beyond Langfuse's retention. Each run writes `<suite>/<run_id>/manifest.json` and `results.jsonl` in the format the evals repository's `dfo-evals` library defines, and the evals repository publishes the results page at `site/index.html`.

The apis repository's nightly eval writes its runs as `dfo-dev-apis-eval-writer`, which holds `roles/storage.objectCreator` on the bucket, conditioned on objects under `apis-search/`, since a run directory is never overwritten. The `attribute.repo_workflow_ref` binding requires the apis repository's ID and `.github/workflows/eval-nightly.yml` on `refs/heads/dev`. Pull request eval jobs use `dfo-dev-apis-eval-reader` and have no bucket access. The evals repository's workflows run as `dfo-dev-evals-runner`, which holds `roles/storage.objectViewer` on the bucket and `roles/storage.objectUser` conditioned on `site/index.html`, so it can read every run and overwrite the page and cannot alter a run record. Only a run on that repository's default branch, `refs/heads/dev`, can mint it. The evals repository has an entry in the `foundation` stack's `github_repositories` so the shared pool admits its tokens, and `dfo_evals_repository_id` here copies that entry's id.

Add bucket readers to the optional `eval_runs_viewers` object in `dfo-dev-apis-principals` with `scripts/bootstrap-principals.sh edit dev-fin-observatory dfo-dev-apis-principals`. Use a `group:` or `user:` member under a stable label. Then run `gh workflow run apply.yml --ref dev -f stack=apis`. The binding gives each reader `roles/storage.objectViewer` on the bucket, including raw run records. An absent `eval_runs_viewers` key grants zero bindings. This access is configured in dev.

## Alert notifications

Every alert policy in this stack notifies the channel whose display name `alert_notification_channel` holds, looked up in `main.tf` with a `google_monitoring_notification_channel` data source. Plan fails unless exactly one channel in the project has that name. Prod sets it to `one-data-platform-alerts`, a Slack channel made by hand in the console, as "Alerts" in `infra/dfo-prod/apis/README.md` describes, so the stack holds no address. Dev leaves it null, since dev has no channel, and its policies record incidents in Cloud Monitoring without notifying anyone.

The graph release stale, not-running, no-progress and serving policies and the two origin catalogue policies repeat the notification every 24 hours while an incident stays open (`alert_renotify_interval` in `main.tf`). A failed search catalogue build notifies once: without the tick the job runs again only after a publish or a deploy.

## Search failure alert

In `search_alert.tf`, two log metrics on `dfo-dev-apis` feed one alert policy, `Search failing on the apis service`, that fires on either. The first metric counts the lines the service writes at `ERROR` with `event` set to `search_engine_infra_error`, one for every engine infrastructure failure on the streaming resolve or a JSON route, such as Gemini rejecting the key or the graph answering 500. The second counts 5xx answers on `/api/search/resolve` in Cloud Run's request log, which also covers crashes and front-end timeouts the engine never logs. A revision with a key Gemini rejects starts, takes traffic and answers 503 to every search, so these metrics are the only alert for it. Each condition sums its metric across revisions over a rolling 5 minutes and opens at three or more. Over the 14 days to 2026-10-24 prod logged one or two failures in a 5-minute window 17 times outside outages, and three or more only during outages, so the policy stays quiet for a lone failure and opens within 5 minutes of the first three failed searches. The documentation on the policy tells the responder to read the service's errors and compare the Gemini key version the failing revision started on with the previous one. The policy auto-closes after an hour.

## Withheld figures alerts

A search answer shows no figure from a withdrawn dataset. `search_alert.tf` has a log metric and an alert policy for each of the two ways this can go wrong. Both count lines the service writes at `ERROR` with `event` set to the name below, and one line opens the incident.

| Policy                                                         | Line                       | Meaning                                                                                                                                               | Closes                         |
| -------------------------------------------------------------- | -------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------ |
| `Search could not rebuild an answer without withdrawn figures` | `withholding_failed`       | An answer could not be rebuilt without its figures, so it went out bare or in part. No withdrawn figure was shown. The code has a fault.              | An hour after the last line    |
| `Search cannot read which datasets are withdrawn`              | `withdrawn_datasets_stale` | An instance has failed for 2 minutes to read the set of withdrawn datasets. It uses the last set until that is 10 minutes old, then shows no figures. | 10 minutes after the last line |

The second policy opens about a minute after the first line, because Cloud Monitoring lets a condition close on missing data only when its duration is at least 60 seconds. The service reads the set only while searches arrive, so 10 minutes without a search also closes that incident. The documentation on each policy gives the query that shows the cause. A `withholding_failed` line names in `unruled` the model or field that has no ruling, when that is the cause. A revision from before the service wrote these lines leaves both metrics empty.

## Client-call metric

`client_calls.tf` declares a log-based metric, `dfo-dev-client-calls`, over the service's `dfo_platform.request` lines. It counts HTTP requests that name a client in the `X-DFO-Client` header, labelled by `client` and `status`, whether they come through the website or straight to this service. The `client` label is `dfo-python`, `dfo-ts`, or empty for any other name.

The count is of requests, so one library call that polls, re-posts, retries or downloads files counts many times. A browser's dataset download carries no `X-DFO-Client` and is missed, and so is anything refused before the app logs it: the website's and Cloudflare's rate limits, a crash, a front-end timeout. Use the `run.googleapis.com/requests` log for failure rates. Dev's series includes the sdk repository's daily end-to-end workflow.

## The async worker

`datasets_worker.tf` declares a second Cloud Run service, `dfo-dev-datasets-worker`, for Datasets mints whose estimate exceeds the synchronous budget. A mint over that budget returns 202 with an operation id instead of running inline; the mint door enqueues a Cloud Tasks task naming that id, the worker claims the corresponding leased row in `datasets.operation`, runs the same materialisation path the synchronous door runs, and the caller polls the operation id for the result.

It runs as its own service account, `dfo-dev-datasets-worker-run`, with its own Postgres IAM user (`google_sql_user.datasets_worker_runtime`). The account holds object create and view on the working and pinned buckets, view on the origin catalogue bucket and Cloud SQL client and login. The worker-role migration in dfo-apis grants the apis runtime role to the worker's database user, so the worker reads and writes `datasets.operation` and the version tables with the same privileges as the mint door. The datasets migrate job receives the worker's database user name as `DATASET_STORE_WORKER_DB_USER` for that grant.

The service sets `ingress = "INGRESS_TRAFFIC_INTERNAL_ONLY"` and grants `roles/run.invoker` to one dedicated bearer identity, `dfo-dev-worker-invoker`, rather than `allUsers`: Cloud Tasks mints an OIDC token as that account when it dispatches a task, and Cloud Run IAM verifies the token before the request reaches the container. The app itself checks the token's audience and email as a second layer (out of scope here). `dfo-dev-datasets-worker` is declared as a raw `google_cloud_run_v2_service` rather than through `../../modules/cloud-run-service`: that module always mints its own dedicated runtime account, the same divergence the two migrate Jobs already have from the module for a different reason (Jobs aren't modelled by it at all).

The queue, `dfo-dev-datasets-worker` (Cloud Tasks), bounds concurrent dispatches to 4, matching the service's `max_instance_count`. `dispatch_deadline` is not a queue-level setting on `google_cloud_tasks_queue` — the app sets it per task at 1800 seconds, Cloud Tasks' own ceiling for an HTTP target, and the worker's container timeout (1860 seconds) sits just above it so Cloud Run never cancels a request Cloud Tasks is still willing to wait on. The apis runtime identity gets `roles/cloudtasks.enqueuer` on this one queue and `roles/iam.serviceAccountUser` on the invoker identity's own resource, never project-wide, so enqueuing a task can name the invoker account as the task's OIDC principal without reaching any other service account in the project. Each claimed operation holds a static lease of `run_deadline_seconds = 1620` from `claimed_at`: a 1,500 s work deadline plus 120 s of grace. A delivery inside the lease answers 409, and only a delivery after `claimed_at + 1620 s` can re-claim. The retry bounds (`max_attempts = 3`, `min_backoff = "1680s"`, `max_backoff = "1680s"`, `max_doublings = 0`, `max_retry_duration = "3360s"`) keep the first retry out of that lease. A worker that dies the instant it claims fails its delivery at or after `claimed_at`, and the retry lands 1,680 s later, 60 s past the lease. A shorter `min_backoff` meets the live lease, gets a 409 and burns an attempt. `datasets_worker.tf` derives the backoff from the 1,620 s lease plus 60 s of slack for clock skew, so the two cannot drift apart in this stack. Cloud Tasks stops retrying only when `max_attempts` is reached and `max_retry_duration` has passed, so a longer duration adds attempts beyond `max_attempts`. `max_retry_duration` is therefore `(max_attempts - 1) * min_backoff`, the fastest start of the last attempt, which makes `max_attempts` the exact bound. If every attempt runs the full 1,800 s dispatch deadline, the three attempts take 3 * 1,800 + 2 * 1,680 = 8,760 s. A full backlog of 20 operations (`DATASETS_OPERATION_BACKLOG_MAX`) drains 4 dispatches at a time, so a delivery waits up to ceil(20 / 4) * 1,800 = 9,000 s for a slot, and retries of other tasks compete for the same slots. `DATASETS_OPERATION_DEADLINE_SECONDS` is dfo-apis's own deadline for one submission of an operation, which the apis service and the worker both read: an operation still unfinished that long after its dispatch fails retryable at the next poll, whatever the queue still holds. It lets each of the three deliveries wait out a full backlog and run its dispatch deadline, with the two backoffs and a 240 s margin: 3 * (9,000 + 1,800) + 2 * 1,680 + 240 = 36,000 s. `DATASETS_OPERATION_MAX_ATTEMPTS` carries `max_attempts`. All are derived from the same locals.

`main.tf`'s env carries `DFO_WORKER_URL`, `DFO_WORKER_INVOKER_SERVICE_ACCOUNT` and `DFO_TASKS_QUEUE`, read from this file's outputs, for the mint door to dispatch an over-budget operation. The worker service mounts the same first two values on itself, because its shared config module reads them unconditionally regardless of surface. `google_cloud_run_v2_service.datasets_worker.uri` can't supply either value there — a resource cannot reference its own computed attribute — so both mounts read `local.datasets_worker_url`, this stack's own deterministic Cloud Run URL (`https://<service-name>-<project-number>.<region>.run.app`, per ["Invoke with an HTTPS request"](https://cloud.google.com/run/docs/triggering/https-request)), built from a `data "google_project"` lookup instead. `main.tf` and `datasets_worker.tf` read that same local, so the URL the worker sees on itself and the one the apis service dispatches to can never disagree.

A second queue, `dfo-dev-datasets-worker-background`, takes the tasks of v2 builds asked at `priority=background` and dispatches one at a time (`max_concurrent_dispatches = 1`), with the first queue's retry settings. File jobs, foreground builds and a queued background build that a foreground request joins go to the first queue. The apis runtime identity and the worker's identity each hold `roles/cloudtasks.enqueuer` on it. The apis runtime identity also holds `roles/cloudtasks.viewer` on both queues, for the maintenance Job's `recover`, which asks the queue whether a v2 job's task still exists before it dispatches the job again. Without the grant on either queue, every `recover` run fails. The apis service, the worker and the maintenance Job read it as `DFO_TASKS_BACKGROUND_QUEUE`; dfo-apis sends every task to `DFO_TASKS_QUEUE` when it is unset. A worker that hangs holds this queue for the 1,800 s dispatch deadline.

The deploy pipeline updates this service's image with the same image-only `gcloud run services update` call it already makes against the apis service, so the deployer identity carries the matching grants: `roles/run.developer` on the worker service and `roles/iam.serviceAccountUser` on the worker's runtime service account, both declared in `datasets_worker.tf` alongside the apis service's own equivalents.

## Datasets maintenance

`datasets_maintenance_job.tf` declares the Cloud Run Job `dfo-dev-datasets-maintenance`. It runs the apis image with the entrypoint `datasets-maintenance` and no default args, so an execution names its task in the args. The Job runs as the apis runtime service account, which holds object create and view on the working and pinned buckets and the runtime Postgres role. Its environment carries `DATASETS_ARTIFACT_BUCKET_WORKING`, `DATASETS_ARTIFACT_BUCKET_PINNED`, `DATASET_STORE_INSTANCE_CONNECTION_NAME`, `DATASET_STORE_RUNTIME_DB_USER`, `PRESENTATION_STORE_INSTANCE_CONNECTION_NAME`, `PRESENTATION_STORE_RUNTIME_DB_USER` and `DATASETS_OPERATION_DEADLINE_SECONDS` (the deadline `age-operations` judges an abandoned operation by), the same values the apis service reads. `DATASETS_GRAPH_BASE_URL`, `DATASETS_SDMX_BASE_URL`, `UN_GRAPH_BASE_URL` and `ORIGIN_CATALOGUE_URI` carry the apis service's values, so a task that re-probes dataset members reads the same graph, SDMX endpoint, UN System Data Commons and origin catalogue the service does. `DATASETS_GRAPH_TOKEN` is unset, because the graph serves reads anonymously. The Job runs on the service's PSC subnet with the same `PRIVATE_RANGES_ONLY` egress, and its runtime service account reads the catalogue bucket through `origin_catalogue_apis_runtime_viewer`. The Presentation pair lets `normalise-recipes` and `take-down-share` reach the Presentation store as the same runtime Postgres role the service uses, so they need no further grant. When `graph_release_serving` is true it also carries `GRAPH_RELEASE_URI`, the apis service's value, because `backfill-descriptions`, which every deploy runs, and `render-ahead` open the graph release. The apis runtime service account reads that bucket through `graph_release_apis_runtime_viewer`. `DFO_PUBLIC_SITE_URL` and `DFO_SITE_DATASET_LINKS` come from `local.datasets_site_env`, the map the apis service and the worker read ("Public site origin" above).

`render-ahead` renders, from the head of each dataset an analysis read in the last 14 days, the renderings read in that window that the head does not yet record, as the datasets worker renders them. It builds the worker's dependencies, so it needs the origin, the graph and SDMX endpoints, the origin catalogue, the graph release, the buckets and the database, all of which the Job carries, and the worker's 4 GiB, which the Job has. It starts no render after 45 minutes, within the Job's 3600-second timeout, and a second run renders nothing. Cloud Scheduler runs it daily (below); run it by hand after a deploy or a graph release that moves the rendering stamp:

```bash
gcloud run jobs execute dfo-dev-datasets-maintenance \
  --region=northamerica-northeast1 --project=dev-fin-observatory \
  --args=render-ahead --wait
```

Four tasks run from Cloud Scheduler as `dfo-dev-datasets-sweep` (daily, 03:00 UTC), `dfo-dev-datasets-age-operations` (daily, 03:30 UTC), `dfo-dev-datasets-render-ahead` (daily, 04:00 UTC) and `dfo-dev-datasets-sweep-export-claims` (every five minutes). `sweep` reads both artifact tiers and logs orphaned, missing and unreferenced counts, and settles expired export claims. `sweep-export-claims` settles expired export claims. `age-operations` fails every abandoned row of `datasets.operation` as retryable (a `pending` or lease-ended `running` operation past `DATASETS_OPERATION_DEADLINE_SECONDS`, which the Job reads from the same local as the service and the worker, or a lease-ended one whose final delivery claimed it), then deletes `done` and `failed` rows older than 30 days. The runtime role can update and delete there: dataset_store migration `0001_bootstrap.sql` grants it SELECT, INSERT, UPDATE and DELETE on every later table in the `datasets` schema through `ALTER DEFAULT PRIVILEGES`. Each trigger posts to the Cloud Run Admin API with a container args override, as a dedicated service account (`dfo-dev-dsmaint-scheduler`) that holds `roles/run.jobsExecutorWithOverrides` on this one Job. `roles/run.invoker` is not enough, because an args override needs `run.jobs.runWithOverrides`. With `datasets_recover_schedule_enabled` set, a fifth trigger, `dfo-dev-datasets-recover`, runs `recover` every five minutes: it copies to the pinned bucket the files of v2 versions whose keep stalled, and dispatches again to the worker queue the v2 jobs whose lease lapsed or whose task was lost. The Job carries `DFO_TASKS_QUEUE`, `DFO_TASKS_BACKGROUND_QUEUE`, `DFO_WORKER_URL` and `DFO_WORKER_INVOKER_SERVICE_ACCOUNT` with the service's values, and the runtime identity already holds `roles/cloudtasks.enqueuer` on both queues and `roles/iam.serviceAccountUser` on the worker invoker identity. The variable defaults to false, and an image without the task fails each run on the unknown task name.

`backfill-frame1` has no trigger. Run it once per environment, after the image that carries it is deployed to the Job:

```bash
gcloud run jobs execute dfo-dev-datasets-maintenance \
  --region=northamerica-northeast1 --project=dev-fin-observatory \
  --args=backfill-frame1 --wait
```

The deployer holds `roles/run.developer` on the Job, so the deploy pipeline can move its image with `gcloud run jobs update --image` (the name reaches dfo-apis as `JOB_DATASETS_MAINTENANCE`) and an operator can run the command above. Prod uses the same command with `dfo-prod-datasets-maintenance`, `--project=prod-fin-observatory` and `--region=europe-west1`.

## Search eval reader

`eval_reader.tf` gives the apis repo's search eval workflows a read-only identity, `dfo-dev-apis-eval-reader`. It holds `roles/storage.objectViewer` on the origin catalogue and graph release buckets and no project role. It also holds `roles/run.invoker` on `dfo-dev-apis` and on the Data Commons service, so the eval jobs call the service with an ID token minted as this account, and `roles/iam.serviceAccountOpenIdTokenCreator` on itself, which the IAM Credentials `generateIdToken` call needs when the job's credentials are this account's own. Any GitHub Actions run in `DevelopmentFinanceObservatory/apis` may impersonate it through the shared pool, matched on `attribute.repository_id`, since pull requests and pushes run the eval too. So it holds no application grant on the service ("Workload grants" below). The pool's mapping carries no event attribute, and changing that mapping risks every GitHub run's access to GCP.

The pool id and the apis repository's id reach this stack as `github_wif_pool_id` and `dfo_apis_repository_id` defaults copied from the `foundation` stack. The apis repo needs two repository secrets for the eval workflows, because they run on pull requests and cannot read the `dev` environment's `WIF_PROVIDER` and `WIF_SA`. `EVAL_WIF_SA` takes the `eval_reader_service_account_email` output. `EVAL_WIF_PROVIDER` takes the `foundation` stack's `workload_identity_provider` output, `projects/41292283861/locations/global/workloadIdentityPools/github-pool/providers/github`.

## Search eval nightly

`eval_nightly.tf` gives the apis repo's nightly eval, `eval-nightly.yml`, its own caller identity, `dfo-dev-apis-eval-nightly`. The nightly reads the members of the datasets it judges from `/internal/datasets/records/`, which needs the `records` grant, and dev gives that grant to this account alone. Every apis workflow can mint the eval reader above, pull request jobs included, so the grant does not name it.

The account holds `roles/storage.objectViewer` on the origin catalogue and graph release buckets, `roles/run.invoker` on `dfo-dev-apis` and on the Data Commons service, and `roles/iam.serviceAccountOpenIdTokenCreator` on itself, and no project role. Its WIF binding matches `attribute.repo_workflow_ref`, which requires the apis repository's id and `.github/workflows/eval-nightly.yml` on `refs/heads/dev`, as the run writer's does in `eval_runs.tf`. A nightly dispatched from another branch cannot mint it. Writing run records stays with that writer.

The workflow authenticates as the account that the apis repository's secret `EVAL_NIGHTLY_WIF_SA` names. Set it to the `apis_eval_nightly_service_account_email` output. A run that authenticates as the eval reader gets no member record. The nightly also needs the `/v2` datasets routes, which hold the member reader, so "Order of the account switch" below puts it last.

## Search query parser

`parser_service.tf` declares `dfo-dev-search-parser`, a Cloud Run service that reads raw_text search queries with a fine-tuned FunctionGemma pair: the full model and a slice of it with a 65,536-token vocabulary, each in its own llama-server behind one HTTP app. The image is built from DevelopmentFinanceObservatory/search-parser's `deploy/serve/Dockerfile` and pushed by hand to the `search-parser` Artifact Registry repository, which the same file declares, and `parser_service.image` in `env.auto.tfvars` names it. Terraform owns the image, so a new image rolls the service on apply.

The service runs gen2 with 4 vCPU, 2 GiB, concurrency 8, one to two instances, request-based CPU and startup CPU boost, and an HTTP startup probe on `/health`, which answers 200 once both llama-servers do. `LLAMA_ARG_CACHE_RAM` is 0, which turns off llama-server's cache of finished prompts: with it on, memory grows with every new question. Its runtime account, `dfo-dev-search-parser-run`, holds no roles. The apis runtime account holds `roles/run.invoker` on the service and sends an ID token minted from the metadata server with each call.

`main.tf` sets `SEARCH_PARSER_SERVICE_URL` on the apis service from the parser service's URL, with `SEARCH_PARSER_SERVICE_MODEL` and `SEARCH_PARSER_SERVICE_TIMEOUT_S` from the same variable. dfo-apis falls back to Gemini on any failed or slow parse, and a run of failures opens its breaker. With `parser_service` null the stack declares none of this and leaves the URL unset, which sends every raw_text query to the Gemini fallback.

`parser_service` gates this in two steps, since the service's first revision needs an image and the image needs the repository. Null declares nothing. Set with no `image`, it declares only the repository. Set with an `image`, it declares the service, its account, the invoker grant and the apis env. `infra/dfo-prod/apis/README.md` gives production's two steps. To bring the service up in dev:

1. Apply this stack with `parser_service` holding only `model`. The apply creates `northamerica-northeast1-docker.pkg.dev/dev-fin-observatory/search-parser`, the `parser_repository` output.

2. From the root of a DevelopmentFinanceObservatory/search-parser checkout, with the model files under `models/`, build the image for Cloud Run's platform and push it. The Dockerfile's defaults name the exp8 pair, so the build args select exp9, and the image's `/health` then reports the model id in `env.auto.tfvars`.

   ```bash
   gcloud auth configure-docker northamerica-northeast1-docker.pkg.dev
   docker buildx build --platform linux/amd64 -f deploy/serve/Dockerfile \
     --build-arg FULL_MODEL=models/gguf/exp9-D-all-Q8_0.gguf \
     --build-arg FAST_MODEL=models/sliced/gguf/exp9-D-all-65k-Q8_0.gguf \
     --build-arg FULL_TOKENIZER=models/exp9-D-all/merged/tokenizer.json \
     --build-arg KEPT_IDS=models/sliced/exp9-D-all-65k/old_to_new.json \
     -t northamerica-northeast1-docker.pkg.dev/dev-fin-observatory/search-parser/parser-serve:exp9-D-all-Q8_0 \
     --push .
   gcloud artifacts docker images describe \
     northamerica-northeast1-docker.pkg.dev/dev-fin-observatory/search-parser/parser-serve:exp9-D-all-Q8_0 \
     --format='value(image_summary.digest)'
   ```

3. Set `parser_service.image` in `env.auto.tfvars` to the digest path, `northamerica-northeast1-docker.pkg.dev/dev-fin-observatory/search-parser/parser-serve@sha256:<digest>`, so a retagged image cannot change the service. Deploy a dfo-apis build that reads `SEARCH_PARSER_SERVICE_URL` to dev first (DevelopmentFinanceObservatory/apis#952).

4. Apply again. The apply creates `dfo-dev-search-parser` from the image and sets the three `SEARCH_PARSER_SERVICE_*` variables on `dfo-dev-apis`, which rolls it.

5. Run the canary. `/health` on the `parser_service_url` output answers 200 with the model id, and after a few raw_text searches against dev the apis logs show ReadRecords with `parser:exp9-D-all-Q8_0+exp9-D-all-65k-Q8_0`, alongside any Gemini fallback reads. Only fallback reads mean the apis service is not reaching the parser.

   ```bash
   curl -H "Authorization: Bearer $(gcloud auth print-identity-token)" \
     "$(terraform -chdir=infra/dfo-dev/apis output -raw parser_service_url)/health"
   ```

A later image follows steps 2 to 4 with a new tag, and the model id in `model` changes with the model pair.

## Deploy order

The apis service's readiness depends on the origin catalogue existing. The deploy workflow points `dfo-dev-origin-catalogue-candidate` at the new image (`gcloud run jobs update --image`) and runs a verify, a build and a verify execution on it (`gcloud run jobs execute --wait`, the same calls it runs against the migrate Jobs) before the datasets worker and the apis service move to the new image, since both raise at startup when no catalogue loads. Right after traffic moves, it moves the scheduled `dfo-dev-origin-catalogue` to the new image. In the reverse order a service revision that raises at startup races a Job that has not yet produced an artifact.

## State bootstrap

This stack's state prefix has to exist before CI can plan it. `terraform init` creates the state on first run, creating it takes a lock on the bucket, and the read-only `dfo-infra-planner` service account CI plans as cannot write there. Until the prefix exists, `plan (apis)` fails on init with a 403 on `terraform/state/dfo-dev/apis/default.tflock`, and no flag on `init` avoids it: the write is the state creation, not the lock.

An owner with local credentials runs this once:

```bash
just auth
(cd infra/dfo-dev/apis && terraform init)
```

Every plan after that is an ordinary read. This applies to any new stack, not just this one.

## Handoff after `apply`

`dfo-apis`'s deploy workflow reads `REGION`, `PROJECT_ID`, `AR_REPO`, `SERVICE_APIS`, `SERVICE_WORKER`, `JOB_DATASETS_MIGRATE`, `JOB_DATASETS_MAINTENANCE`, `JOB_PRESENTATION_MIGRATE`, `JOB_ORIGIN_CATALOGUE`, `JOB_ORIGIN_CATALOGUE_CANDIDATE`, `JOB_GRAPH_RELEASE` and `JOB_SEARCH_CATALOGUE` as variables and `WIF_PROVIDER` and `WIF_SA` as secrets from its `dev` GitHub Environment. Each is an output of this stack or `foundation`, and `deploy_values` in `scripts/deploy-targets.sh` maps each name to its output.

Run **`just handoff apis`** (`scripts/handoff.sh dfo-dev apis`) after applying the `foundation` and `apis` stacks, and again after either renames a resource it hands over. It reads those outputs and sets them on `dfo-apis`'s `dev` GitHub Environment with `gh`, using your GitHub login. Nothing else sets them.

The script uses `gh` because a Terraform `integrations/github` resource would need a long-lived GitHub admin credential stored in Secret Manager, which defeats the keyless WIF design. `dfo-apis`'s `deploy/README.md` describes how its workflow uses each value.

## Visitor token verification

Publish the environment's public ES256 JWKS out of band to `dfo-dev-token-verify-keys`. Set `token_verify_keys_version` to its numeric version. The API runtime reads `/var/run/dfo-tokens/verify-keys.json` with issuer `https://dfo-dev.tokens.developmentfinance.org` and audience `api.developmentfinance.org`. Keep the old public key in the JWKS during signing key rotation until old tokens expire and any revision that signed them has stopped. Use a distinct key pair and `kid` in each environment.

## Workload grants

The API admits a first-party caller by its Google service account. The caller mints an ID token for `datasets_service_token_audience` and sends it as `x-dfo-service-token`, beside the copy Cloud Run IAM checks. The audience is the URL the callers use, `dfo_apis_url` in ../ai and `search_api_base` in ../website. The API refuses a token for any other, another URL of the same service included, and `scripts/apis-settings-parity.test.sh` fails when the three differ. `principal_accounts.tf` in the shared stack derives the accounts from the environment's name:

| Grant                | dfo-dev                       | dfo-v2               | dfo-prod                         |
| -------------------- | ----------------------------- | -------------------- | -------------------------------- |
| `publish`            | `dfo-dev-ai-run`              | `dfo-v2-ai-run`      | `dfo-prod-ai-run`                |
| `refresh`            | the ai and website accounts   | the same two         | the same two                     |
| `component_accounts` | `dfo-dev-website-staging-run` | `dfo-v2-website-run` | `dfo-prod-website-run`           |
| `pin`                | the website account           | the same             | the same                         |
| `verify`             | none                          | none                 | `dfo-prod-analytics-replay`      |
| `records`            | `dfo-dev-apis-eval-nightly`   | none                 | `dfo-prod-analytics-topic-specs` |
| `share_import`       | none                          | none                 | none                             |

`v2_settings.DATASETS_PRINCIPAL_SOURCE` says what an API image that still reads shared secrets goes by, and each environment sets its own. On `account` only the token above grants anything. On `secret` only the `x-dfo-principal` value does, and with an audience set the request logs also carry `service_account` and `principal_account_grants`, the grants the token would give. An image without the setting ignores it. The secret mounts stay, so an environment can go back by setting `secret` again.

### Callers that `account` refuses

On an image that reads both, `account` refuses every caller that sends only a shared secret:

- A website or ai release that does not send `x-dfo-service-token`. Neither repository's `dev` branch does before its `v2` branch is merged. A live share stops refreshing, and Studio stops publishing.
- The website's share migration Job, in every release. It proves itself to `PUT /api/presentation/shares/{share_id}/import` with its own secret, it runs as the website's account, and no account holds `share_import`.
- In production, the replay Job, until its image is built from an analytics commit that sends the token. Its share sample and verify calls are refused.
- A person or a local service that sends a secret read from Secret Manager, such as a local ai harness pointed at this environment with `LIVE_REFRESH_PRINCIPAL`. It needs a token minted as an account that holds the grant.

The sdk end-to-end workflow, the eval reader and the deployer send no secret and use no route that needs a grant.

### Order of the account switch

A merge to `dev` applies this stack, so `env.auto.tfvars` holds `secret` with the `recover` and `reconcile-slot-holds` schedules off, and the switch is a second edit:

1. Merge the audience and the accounts. In secret mode the audience only adds the account each token names to the request logs, and an API image that does not read it ignores it.
2. Finish the share migration, or accept that its Job cannot run while `account` is on.
3. Deploy the dfo-apis image that serves `/api` and `/v2` together, and the website and ai releases that send `x-dfo-service-token`.
4. In the request logs, check each caller's lines. `principal_grants` holds the grant of the one secret the request sent, and `principal_account_grants` holds every grant its account has. The second must contain the first and match the account's row in the table above, and another account must show none. `records` shows only on the `/internal/datasets/records/` routes.
5. In an edit of its own, set `DATASETS_PRINCIPAL_SOURCE` to `"account"`, `datasets_recover_schedule_enabled` to `true` and `datasets_reconcile_slot_holds_schedule_enabled` to `true`. The schedules wait for the image of step 3, because an older image's `datasets-maintenance` has neither task and would fail a run every five minutes and one a day. After the apply, `principal_grants` names the account's grants, and a token of another account gets a 403.
6. Turn `/v2` on in the two edits that "Step 6 component rollout" in `infra/dfo-prod/apis/README.md` describes, with this environment's own token keys version, takedown image and operators. The map is the one in `infra/dfo-prod/apis/v2-on.tfvars`.
7. Deploy the dfo-apis image that serves `/v2` alone, once everything in "Before the image that serves `/v2` alone" below is true.
8. Set `EVAL_NIGHTLY_WIF_SA` in the apis repository, before the first nightly run that reads it, and dispatch `eval-nightly.yml` on `dev`. Without the datasets routes the run stops before its first question.

To undo step 5 while the image of step 3 serves and component writes are off, set `DATASETS_PRINCIPAL_SOURCE` to `"secret"` and apply. `scripts/apis-settings-parity.test.sh` accepts the maps of steps 5 and 6 here, in the states production's README lists. By hand, run it with `V2_SETTINGS_BASE=origin/dev`, since it otherwise compares with `main`.

### Before the image that serves `/v2` alone

dfo-apis's `deploy/README.md`, "What each environment needs before this build runs", holds the full list with the command for each check. All of it must be true in dev and in production before that image is deployed there. This repository sets these:

- `datasets_service_token_audience`, the accounts in the table above, and the three `DFO_*_SURFACE` settings, which are on by default. The image does not start without the audience and a granted account.
- `token_verify_keys_version`, the published version of the environment's token keys. Without it the component routes refuse every visitor token.
- `datasets_recover_schedule_enabled` and `datasets_reconcile_slot_holds_schedule_enabled`, both `true`.
- Component takedown: `DFO_TAKEDOWN_COMPONENTS` `"true"`, `datasets_takedown_image` and `datasets_takedown_operators`, and in production `datasets_edge_purge_token_version` and `datasets_edge_purge_zone_id`.
- `dfo_cors_origins`, with the website's origin on it.
- `DFO_V2_LIVE_SLOT_PASS` `"true"`, followed by a `reconcile-slot-holds` run that exits 0.
- `datasets_backfill_reads_ai_frames` `true` before `admin backfill-cited-frames`. The backfill and then `admin cited-frames-gate` must exit 0 before the deploy, and both again after it. Then set it back to `false`.
- The `render-ahead` and `sweep-export-claims` schedules removed, which pull request #395 of this repository does. The image has neither task. Run `sweep-export-claims` once more on the image that serves, then apply the removal.

The list also needs an assistant release without `probe_readers`, a `repair-definition-rows` dry run that reads 0 and 0, and the migration `1009_component_intent_fill.sql`. Keep `v2_settings` as it is for as long as a rollback to an image that reads it is possible.

## Step 6 component rollout

Rehearse a downgrade to the previous image before enabling account callbacks, executing a withdrawal or admitting writes. On separate isolated copies, delete an account with no components, withdraw a mapped page and create a native component. Pause writes on each copy. Check the rollback refusal after each case, including after cleanup. Verify that the current reader still hides the withdrawn page and that repair still runs.

Get release approval before the first operation that can close this rollback window. Account moves and deletions can record a fence even without component writes. A withdrawal can require the new reader. After any such change, keep compatible readers and recovery workers serving while freezing new writes. Never clear a fence or withdrawal to pass the downgrade check.

The v2 Graph and component groups, component writes and the component takedown walk are independently disabled by default. Mount the readers after the Step 6 migrations. Keep recovery and the daily hold reconciliation running when pausing writes. Drain pending and running `component_pass` operations before rolling worker code back past the component pass runner.

`env.auto.tfvars` lists every v2 setting this stack renders for the API in `v2_settings`, each with its value, and the API service carries the map as its environment. Set `DFO_EMIT_V2_PATHS` to `true` after the equivalent destination readers serve those links. That setting reaches the API service, worker and maintenance Job together so the same version's artifacts agree on their links. `DFO_ADMISSION` stays `modules` until the admission comparison passes, then `classes`. `dfo_cors_origins` must list the website's origin before the website's v2 switches go on: the site's pages post to `/v2/search/resolve` and `/v2/datasets/{id}/versions` through its `/v2` gateway, which forwards the browser's `Origin`, and the API refuses a `/v2` POST from an `Origin` the list lacks. The same list is the CORS allow-list the API's middleware answers every mounted surface with, so each origin on it can call every surface from a browser, not only `/v2`. `scripts/apis-settings-parity.test.sh` fails any apis tfvars file that mounts `/v2` search or datasets without its environment's website origin on the list.

## Component and dataset takedown Job

Set `datasets_takedown_image` to the verified dfo-apis digest and `datasets_takedown_operators` to the authorized operator groups or users before setting `v2_settings.DFO_TAKEDOWN_COMPONENTS` to `true`. Run `datasets-maintenance admin takedown` or `admin withdraw` with argument overrides on `dfo-dev-datasets-takedown`. The Job uses the runtime DML role in both stores and can replace revoked objects in the two Datasets buckets. It reads the served graph release, to find the same table stored under another unit. Terraform reads the digest only when it creates the Job. The API service, the datasets worker and every apis Job that runs the application image carry the whole `v2_settings` map, and `scripts/apis-settings-parity.test.sh` checks that they agree. `DFO_EDGE_PURGE_DATASET_FILES` stays outside the map. Its code default is on, and only the dedicated takedown Job can read the Cloudflare zone credential, so each namespace sets it on the Jobs alone: off on the v2 maintenance Job, on for the production maintenance Job once component takedown is on, and on for the takedown Job in production only.

No deploy moves the Job's image, and an apply leaves it as it is. A takedown starts by pointing the Job at the image the API serves, as dfo-apis's `deploy/takedown.md` describes. The update needs `roles/run.developer` on the Job and `roles/iam.serviceAccountUser` on its account, `dfo-dev-datasets-takedown`. A project owner has both. `datasets_takedown_operators` gives only the right to run the Job. The apis deployer holds neither role, because whoever can act as that account can delete and overwrite every object in both Datasets buckets.
