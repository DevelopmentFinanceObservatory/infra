# edge (prod)

The public edge for developmentfinance.org, in prod only. Cloudflare proxies the zone's records to a global external Application Load Balancer, which routes every request to the `dfo-prod-website` Cloud Run service. The `.tf` files are symlinks to `infra/stacks/edge`. This directory has prod's backend, tfvars and lock file.

The load balancer listens on 443 only. Cloudflare's Always Use HTTPS redirects plain HTTP at the edge.

## Origin lock

The Cloud Armor policy `dfo-prod-edge` answers 403 to every request without the header `x-dfo-edge-auth` set to a shared secret. Cloudflare's Transform Rule adds the header, so only traffic that passed Cloudflare's rate limit and Access rules reaches the website. Somebody else's Cloudflare zone, pointed at the load balancer's address, gets the 403.

The secret is in the stack's state, and anyone with `compute.securityPolicies.get` on `prod-fin-observatory` can read it from the policy. Whoever has the value can reach the origin through a zone of their own, so rotate it if it leaks.

To send a request to the load balancer directly, bypassing Cloudflare:

```bash
curl --resolve developmentfinance.org:443:"$(terraform output -raw lb_ipv4)" \
  -H "x-dfo-edge-auth: $(terraform output -raw origin_auth_header_value)" \
  https://developmentfinance.org/
```

## Rotating the origin secret

Bump `origin_auth_rotation` in `infra/stacks/edge/origin_secret.tf` and merge. The apply rewrites the Cloud Armor rule and the Cloudflare rule in one run, and requests fail with a 403 for a few seconds between the two writes. Rotate at a quiet hour.

## Certificate

Certificate Manager issues one managed certificate for `developmentfinance.org` and `*.developmentfinance.org`. Cloudflare's SSL mode is Full (strict), so it validates this certificate on every request to the origin.

Google proves control of the domain through the CNAME `_acme-challenge_<suffix>.developmentfinance.org`, which the stack creates in Cloudflare, unproxied. The authorisation is of type `PER_PROJECT_RECORD`, since the fixed-record type would use `_acme-challenge.developmentfinance.org`, where Cloudflare's Universal SSL serves its own TXT records and Google requires the CNAME to be alone. The certificate stays in `PROVISIONING` until Google sees the CNAME. Check that it is `ACTIVE` before sending traffic to the load balancer:

```bash
gcloud certificate-manager certificates describe dfo-prod-edge \
  --project prod-fin-observatory --format 'value(managed.state)'
```

## Cloudflare

The stack manages these parts of the `developmentfinance.org` zone. The Logpush job and the `http_log_custom_fields` ruleset belong to the edge-logs stack. A zone has one entrypoint ruleset per phase, so a phase that already has one must be imported.

- DNS. While `serve_from_lb` is true, the apex and `www` point at the load balancer. False points them back at the holding page (`35.186.240.63`, the `devfinance-redirect-ip` load balancer in `one-data-commons`). `preview` and `mcp` always point at the load balancer. The three SES DKIM CNAMEs, for mail from `studio@developmentfinance.org`, must stay DNS only. The `MS=` and `_gh-developmentfinanceobservatory-o` TXT records stay unmanaged.
- Redirect. `www`, and every path on `mcp.developmentfinance.org` that does not start with `/mcp`, go to `https://developmentfinance.org` with a 301, path and query kept.
- Rate limit. The Pro plan allows two rules. Each counts per IP and Cloudflare data centre over 60 s and blocks for 10 minutes: `edge_studio_requests_per_minute` for the Studio routes, and `edge_api_requests_per_minute` for the other data API routes together, `/v2` included while `edge_v2_rate_limit_enabled` is set. `/mcp` and `/v2/mcp` have no edge limit, since MCP connectors call from a few shared provider addresses and a limit would block all of a connector's users together. The harness caps `/mcp` tool calls per instance with `COMBINED_MCP_REQUESTS_PER_S` and `COMBINED_MCP_BURST`, set in `infra/stacks/ai/main.tf`.
- Cache, while `edge_cache_enabled` is true, which needs the edge-logs stack's Logpush job ("Logpush"). See "Cache rules" below.
- Managed WAF. The Cloudflare Managed Ruleset runs at its default actions. The OWASP Core Ruleset runs at paranoia level 1 and only logs, so a request scoring 40 or more appears in Security Events with the action Log and still reaches the origin. Review those events before changing the action to block.
- Access on the preview host, for `preview_access_email_domains` and any `preview_access_emails`, with a 24-hour session. It uses the account's Zero Trust organisation and identity providers, which the stack leaves alone. The preview host serves the production website. Sign-in and OAuth callbacks work only on the origin in `BETTER_AUTH_URL` (the `website_url` tfvar) and fail on the preview host; browsing, search, downloads and guest Studio work there.

A plan with the read-only token, as CI runs, prints `failed to make http request for the dry run ... 403` for the rulesets. This is expected, because Cloudflare's ruleset dry run needs write permission.

**Cache rules.** One rule makes dataset files, dataset manifests, derived frames' files and the heads lookup (`/api/datasets/heads?spec_id=<id>`) cache-eligible under `/api/datasets/` and `/api/v1/datasets/`. Cloudflare follows the website's `Cache-Control` and stores nothing when a response has none. These limits have reasons:

- A request with an `Authorization` or `X-API-Key` header goes to the website, which counts every keyed read against the key's account.
- Only GET is eligible. Cloudflare would answer a HEAD from a cached GET and fetch a cold one as a GET ([cache behaviour](https://developers.cloudflare.com/cache/concepts/cache-behavior/)), and the Logpush job records GET only.
- The rule tests both prefixes case-sensitively, as the Logpush filter does, so the cache serves nothing that the filter misses.
- Share slot data and the `/file` selector stay uncached. A share that is withdrawn has no purge path.
- A derived frame's file stays at the edge for 300 s at most, since a revocation cannot name the frames computed from the revoked version. A heads answer stays for 300 s too.
- Cloudflare's [default cache key](https://developers.cloudflare.com/cache/how-to/cache-keys/) includes the `Origin` header, so each origin has its own cached copy. Set no custom cache key that excludes `Origin`.

With `edge_v2_cache_enabled` set, which requires `edge_cache_enabled`, a second rule makes every `/v2` GET cache-eligible and follows the API's `Cache-Control`. It never stores a `302`, since the file redirect points to a signed storage URL. A `/v2/components` read with `Authorization` or `X-API-Key` goes to the origin. Every other `/v2` read is served from the cache whatever credential it has.

`edge_v2_cache_enabled` is off. Before it is turned on:

- A takedown, a withdrawal, an unpublish and a delete must purge the copies of components and pages too. dfo-apis purges the tags of dataset files alone.
- A `/v2/components` read with the website's session cookie must go to the origin, since the website answers it for the signed-in owner.
- The Logpush filter must cover every `/v2` path that the rule caches. It covers `/v2/datasets/`.
- A cached read with an API key is not counted against the key's account, so decide whether keyed reads go to the origin.

### Before the first apply of the cache rule

The rule is live in prod, and this matters only when it is created again. Creating the ruleset fails when the zone already has one for `http_request_cache_settings`. List it with a token that has Cache Rules Read:

```bash
curl -sS "https://api.cloudflare.com/client/v4/zones/e837f8819d4b16dce14e17cbe6ba3716/rulesets" \
  -H "Authorization: Bearer $(security find-generic-password -s dfo-cloudflare-edge-plan -w)" |
  jq '.result[] | select(.phase == "http_request_cache_settings") | {id, name, kind, phase}'
```

An empty answer means the create works. Otherwise read the listed rules first, since the apply replaces them. Uncomment the `import` block for `cloudflare_ruleset.cache[0]` in `cloudflare_rules.tf`, put the listed `id` in it, and make the resource's `name` and `kind` match the listed ones, since a change would replace the ruleset. Comment the block out again once state has the ruleset.

## Logpush

The `dataset-reads` Logpush job writes one line for every GET the edge handles on a dataset path, cache hits included, unsampled, to the telemetry stack's bucket. A read Cloudflare answers from its cache never reaches the website, so these lines are the only record of it. [`infra/dfo-prod/edge-logs/README.md`](../edge-logs/README.md) has the job, its fields, its cost and its health checks.

The cache ruleset has a precondition that fails unless exactly one job named `dataset-reads` is enabled, has delivered (`last_complete`), and reports no `last_error` or `error_message`, which Cloudflare sets while the job is failing. Reading the job needs Logs Write on the zone. `plan-prod.yml` sets `TF_VAR_edge_cache_logpush_check=false` on pull-request plans, whose token is read-only. A local plan with the plan token needs the same export.

### Apply order for the cache

Each step is its own merge to main, since `apply.yml` runs the three stacks side by side:

1. Apply the telemetry stack, which creates the bucket.
2. Set `edge_logpush_bucket` in `infra/dfo-prod/edge-logs/env.auto.tfvars` and apply the edge-logs stack, which creates the job.
3. Send a read and run `scripts/check-edge-logpush.sh` until it passes.
4. Confirm that the latest scheduled execution of the edge extract Job succeeded: `gcloud run jobs executions list --job=dfo-prod-analytics-edge --region=europe-west1 --project=prod-fin-observatory --limit=3`. It loads the lines into `edge_export.deliveries` ("Analytics jobs" in `infra/dfo-prod/telemetry/README.md`). Without it, every read the cache answers stays in the bucket and expires there after three days.
5. Set `edge_cache_enabled = true` in `infra/dfo-prod/edge/env.auto.tfvars` and apply this stack. Then run `scripts/check-edge-cache.sh` ("Checking the cache after an apply"), `scripts/check-edge-logpush.sh` again, which should now count `hit` lines, and the check in "Confirming that a miss and a hit both reach BigQuery". The cache is live only when that check passes.

To turn the cache off, set `edge_cache_enabled` to false and apply; the ruleset is deleted. Remove the job only after that.

## Revoking a dataset version

A revoked version answers 410 at the API, but Cloudflare keeps serving the copies it has until they expire, up to a year for a pinned file. The website sets `Cache-Tag: <content_version>` on each cacheable dataset response, so one [purge by tag](https://developers.cloudflare.com/cache/how-to/purge-cache/purge-by-tags/) removes them all.

After the component takedown rollout, execute `admin takedown` on `dfo-prod-datasets-takedown`. The Job withdraws versions and components and purges the dataset tags with its zone-scoped credential. Check the execution result and rerun there if purge fails. See [the API takedown Job runbook](../apis/README.md#component-and-dataset-takedown-job). The manual purge below remains available for earlier revocations.

After the revocation is written in the Datasets database, list its content version and the content version of every version derived from it, since revoking a base version withdraws them too. A derived frame's file, under `/datasets/derived/`, has no list (DevelopmentFinanceObservatory/apis#379) and stays at the edge until its 300 s expire. Purge the dataset versions, at most 100 tags per call:

```bash
CLOUDFLARE_PURGE_API_TOKEN="$(security find-generic-password -s dfo-cloudflare-edge-purge -w)"
curl -sS https://api.cloudflare.com/client/v4/zones/e837f8819d4b16dce14e17cbe6ba3716/purge_cache \
  -H 'Content-Type: application/json' \
  -H "Authorization: Bearer $CLOUDFLARE_PURGE_API_TOKEN" \
  -d '{"tags": ["cv_<hex>", "cv_<hex of a derived version>"]}'
```

The call answers `"success": true` once the purge is queued. Then check that every answer is 410 and comes from no cached copy:

```bash
scripts/check-edge-cache.sh --revoked \
  /api/datasets/spec_<id>/cv_<hex>/files/<digest> \
  '/api/datasets/spec_<id>/cv_<hex>/file?format=csv'
```

Do not use `--after-purge` here: it expects the 200 a live version answers and fails on a 410. A purge cannot reach browser caches, so a returning visitor's browser can show the revoked file for up to an hour (`max-age=3600`).

## Checking the cache after an apply

`scripts/check-edge-cache.sh` checks that each `Origin` variant of a file and its manifest answers `MISS` and then `HIT`, that keyed reads, a HEAD and the `/file` selector bypass the cache, and that every response has `Access-Control-Allow-Origin: *` and no `Cache-Tag`. Its header lists each check. Take the file path from a manifest's artifact `url`, for a version no one has read through the edge since its last purge:

```bash
scripts/check-edge-cache.sh \
  /api/datasets/spec_<id>/cv_<hex>/files/<digest> \
  '/api/datasets/spec_<id>/cv_<hex>/file?format=csv'
```

After purging a live version's tag, `--after-purge` reads each variant once and expects `MISS`. Run it only on a version the first run has already filled. After a revocation, use `--revoked` instead ("Revoking a dataset version").

```bash
scripts/check-edge-cache.sh --after-purge \
  /api/datasets/spec_<id>/cv_<hex>/files/<digest> \
  '/api/datasets/spec_<id>/cv_<hex>/file?format=csv'
```

### Purging for public reads

The website answers a keyless dataset read with `Access-Control-Allow-Origin: *`. An older release echoes the origin, so a rollback to one, or a release that changes these headers, leaves cached copies with the wrong header. Purge once the release serves all traffic:

1. Before the release, pick a version no one has read since its last purge and run `scripts/check-edge-cache.sh` on its file and selector, which fills the cache with the old headers.
2. Once the release serves all traffic, purge both prefixes:

```bash
CLOUDFLARE_PURGE_API_TOKEN="$(security find-generic-password -s dfo-cloudflare-edge-purge -w)"
curl -sS --fail-with-body https://api.cloudflare.com/client/v4/zones/e837f8819d4b16dce14e17cbe6ba3716/purge_cache \
  -H 'Content-Type: application/json' \
  -H "Authorization: Bearer $CLOUDFLARE_PURGE_API_TOKEN" \
  -d '{"prefixes": ["developmentfinance.org/api/v1/datasets/", "developmentfinance.org/api/datasets/"]}' |
  jq -e '.success == true'
```

3. Run `scripts/check-edge-cache.sh --after-purge` on the version from step 1. A `HIT`, or an echoed or missing header, means that the purge did not reach the copies cached before it.

### Confirming that a miss and a hit both reach BigQuery

`check-edge-logpush.sh` stops at the bucket, so this check follows the data into BigQuery. It runs right after the apply in step 5 of "Apply order for the cache", and the cache stays on only if it passes. On a failure, set `edge_cache_enabled` back to false and apply. The batches expire three days after they are written, so finish inside that window.

1. Run `scripts/check-edge-cache.sh` on a version no one has read since its last purge. Note the UTC time before the first read and after the last, and the `spec_<id>` and `cv_<hex>` of the file path.
2. Wait for the next hourly run of `dfo-prod-analytics-edge`, at minute 5. Then run this query with the values from step 1. It counts file reads at the edge, and the dfo-apis delivery lines for the same file:

```bash
bq query --project_id=prod-fin-observatory --location=EU --use_legacy_sql=false \
  "SELECT 'edge' AS source, cache_status AS kind, origin_status IS NOT NULL AS has_origin_status, COUNT(*) AS n
   FROM \`prod-fin-observatory.edge_export.deliveries\`
   WHERE edge_started_at BETWEEN TIMESTAMP '<start>' AND TIMESTAMP '<end>'
     AND spec_id = '<spec_id>' AND content_version = '<content_version>' AND path_kind = 'file'
   GROUP BY kind, has_origin_status
   UNION ALL
   SELECT 'dfo_apis_delivery', 'delivery_line', NULL, COUNT(*)
   FROM \`prod-fin-observatory.dfo_logs._AllLogs\`
   WHERE timestamp BETWEEN TIMESTAMP '<start>' AND TIMESTAMP '<end>'
     AND JSON_VALUE(json_payload, '\$.logger') = 'datasets_api.delivery'
     AND JSON_VALUE(json_payload, '\$.door') = 'files'
     AND JSON_VALUE(json_payload, '\$.spec_id') = '<spec_id>'
     AND JSON_VALUE(json_payload, '\$.content_version') = '<content_version>'"
```

Expected for one run (four variants, each read twice): an `edge` row with `kind` `miss` and `has_origin_status` true, `n` 4; an `edge` row with `kind` `hit` and `has_origin_status` false, `n` 4; and a `dfo_apis_delivery` row with `n` 4. Any other result fails the check. A missing `miss` or `hit` row means the Logpush row did not reach BigQuery, so check the extract Job's latest run. A delivery count below the miss count means a miss did not reach dfo-apis' log. A count above it means a hit did reach the origin.

## Counting dataset reads

`scripts/edge-usage.sh <start_date> <end_date>` estimates the dataset reads at the edge, per UTC day, path kind and cache status, from Cloudflare's GraphQL Analytics API. Use it for the cache hit share and the bytes served from the edge. Cloudflare [samples](https://developers.cloudflare.com/analytics/graphql-api/sampling/) these figures; the Logpush lines are the unsampled record. Never add them to the analytics repository's dataset uses, which count dfo-apis delivery lines. The data go back at least 31 days. The script exits 1 when an answer reaches the 10,000-row limit, so query a shorter range. `EDGE_USAGE_BY_REFERER=1` adds the referring host. Cloudflare's pages do not document `cacheStatus` and `clientRefererHost`, so confirm them by [introspection](https://developers.cloudflare.com/analytics/graphql-api/features/discovery/introspection/) before relying on the output.

The token is the analytics token ("Made by hand first"), or `CLOUDFLARE_ANALYTICS_API_TOKEN`.

## Apply order

Edge applies after `foundation`, which grants the applier its roles and lets it write this stack's state, and after `website`, whose Cloud Run service the load balancer names. Turning the cache on follows "Apply order for the cache".

The first apply can fail with `SERVICE_DISABLED` on the Certificate Manager resources while the API propagates. Recover with a `workflow_dispatch` of `apply.yml` with `stack=edge`. The same dispatch recovers an apply where the `apis` producer tier failed and skipped edge.

## Made by hand first

- A local backend init, `just ENV=dfo-prod STACK=edge bootstrap`, once `foundation` has applied.
- Four Cloudflare API tokens, each made in the Cloudflare dashboard and zone-scoped to developmentfinance.org. Each is in a macOS keychain service:

| Token | Keychain service | Permissions | Used by |
| --- | --- | --- | --- |
| apply | `dfo-cloudflare-edge-apply` | edit on what the stack manages, Cache Rules Edit included, and Logs Write for the edge-logs stack and the cache rule's precondition | the `CLOUDFLARE_API_TOKEN` secret of the `production` environment |
| plan | `dfo-cloudflare-edge-plan` | read, Cache Rules Read included, and no Logs permission | the `CLOUDFLARE_API_TOKEN` secret of the `plan` environment |
| purge | `dfo-cloudflare-edge-purge`, of whoever writes revocations | Cache Purge alone | "Revoking a dataset version" |
| analytics | `dfo-cloudflare-edge-analytics` | Analytics Read alone | `scripts/edge-usage.sh` |

The provider reads only `CLOUDFLARE_API_TOKEN`, so export the apply or plan token under that name for a local run. Terraform reads neither of the last two.
