# Trial address for the v2 API

A load balancer in front of `dfo-v2-apis`, for an address only the team can open: `api-trial.developmentfinance.org`. Nothing in this root is applied, and the settings it needs elsewhere are off by default. Applying it needs the owner's approval.

The first label of the address is `api_name` in `env.auto.tfvars`. A second host, `<name>-services`, serves the website and the AI service.

## What guards the address

| Check                                                                | Where                                                 |
| -------------------------------------------------------------------- | ----------------------------------------------------- |
| Team sign-in or a script's service token on `<name>`                 | Cloudflare Access, `../../stacks/edge/api_address.tf` |
| The website's or the AI service's own token on `<name>-services`     | Cloudflare Access, same file                          |
| Origin secret, and an address in Cloudflare's ranges                 | Cloud Armor, `armor.tf`                               |
| No request to the `run.app` URL from outside the project             | Cloud Run ingress, `public_edge` in `../apis`         |
| Service accounts, visitor tokens, API keys, `Origin` and JSON bodies | The API, with `DFO_PUBLIC_EDGE=true`                  |

The website and the AI service send many people's calls from a few addresses. The flood limit counts per address and the Pro plan allows no further rule, so it covers `<name>` and leaves `<name>-services` out. It is the website's data API rule, with one counter for both: an address's requests to `<name>` and to the production website's data API add up, and passing the limit blocks that address from both for 10 minutes. Cloudflare drops the headers those services prove themselves with from any request to `<name>`.

## Logs

The load balancer writes no request log, since each line would hold the query string. With `exclude_query_string_logs` on in `../apis`, Cloud Logging's `_Default` sink stores no Cloud Run request line of the API whose URL or referer has one. `public_edge` requires that setting. The API's own line for each request has no query, body or key.

The zone's Logpush job (`../../dfo-prod/edge-logs`) has no host condition, so it writes a line for each GET under `/v2/datasets/` on both hosts. The line has the caller's address, user agent and country, the path without its query string, and the `Origin`, `X-DFO-Client` and `Sec-Fetch-Site` headers. It has no API key or token. It also has the `Referer` header as the client sent it, which can hold the query string of the page that linked to the address. On `<name>-services` the address and user agent are the calling service's. The raw lines are deleted three days after they are written. The hourly load into BigQuery keeps the referer's host alone.

Cloudflare's Security Events keep the query string of a request its managed rules flag or the flood limit blocks, and no setting in these roots removes it.

A production address would also need the telemetry stack's sink to leave out the same Cloud Run lines, because a sink copies them before `_Default` drops them.

## Before an apply

`../../dfo-prod/edge` reads the origin secret and manages the Access service tokens on every plan, pull-request plans included. Before `api_address` is set there:

- Both of its Google identities need to read the origin secret: the applier, `dfo-infra-applier`, and the planner, `dfo-infra-planner`, of `prod-fin-observatory`. `origin_secret_readers` here grants it.
- Both of its Cloudflare tokens need an account permission beside their zone ones: Access: Service Tokens Edit on the `production` environment's token, and Access: Service Tokens Read on the `plan` environment's.

## Order

Every step is applied by hand, and each one needs approval.

01. Compare `cloudflare_ipv4_ranges` with [Cloudflare's list](https://www.cloudflare.com/ips-v4), then apply this root. The address answers 403 to everyone.
02. Name the two Google identities of `../../dfo-prod/edge` in `origin_secret_readers`, apply again, and give its two Cloudflare tokens their account permission ("Before an apply").
03. Set `exclude_query_string_logs = true` in `../apis`, and apply. Requests can arrive as soon as the hosts resolve.
04. Set `api_address` in `../../dfo-prod/edge` to this root's `api_address` output, and apply. That creates the DNS records behind Access. Wait for the certificate to become `ACTIVE`.
05. Copy the `api_access_tokens` output of that root into Secret Manager in the v2 project, two secrets for each of the website and the AI service.
06. Deploy API and website images that read the settings below. Set `api_keys` in `../apis`, and `api_key_introspection_accounts` in `../website` to the API's runtime account.
07. Move every caller of the `run.app` URL to `https://<name>-services.developmentfinance.org`. In `../website` that is `search_api_base`, and in `../ai` `dfo_apis_url`. In both, set `apis_public_address = true`, `apis_access_secret_ids`, and `apis_id_token_audience` to `datasets_service_token_audience` in `../apis`, since the API admits a token for its `run.app` origin alone. The services then get `APIS_PUBLIC_ADDRESS`, `APIS_ID_TOKEN_AUDIENCE`, `APIS_ACCESS_CLIENT_ID` and `APIS_ACCESS_CLIENT_SECRET`, as do their Jobs that call the API. The website refuses to start with `APIS_PUBLIC_ADDRESS` and no caller settings. Its v1 `/api` routes do not work at this address, so take this step once v1 is gone from the v2 environment.
08. Set `public_edge = true` in `../apis`. The `run.app` URL refuses outside requests from that apply on, and the application needs account authority to start. The apply also creates the empty secret `dfo-v2-cloudflare-datasets-purge`.
09. Publish a Cloudflare token to that secret, then set `datasets_edge_purge_token_version` and `datasets_edge_purge_zone_id` in `../apis`, and apply ("Withdrawing a dataset").
10. Set `api_cache_enabled = true` in `../../dfo-prod/edge`, and apply. Until then Cloudflare stores nothing of the API's.
11. Set `api_keys_upstream_enabled = true` in `../website`, once v1 is gone from the v2 environment, since `/api/v1` keeps a count of its own. The website then sends each caller's key on, the API counts the metered requests that reach it, and the usage the website shows comes from that count. The website refuses to start with this setting and without `V2_COMPONENT_ACCOUNTS_ENABLED`. A response Cloudflare serves from its cache is not counted.

The API's deploy workflow probes each new revision at its tagged `run.app` URL, from GitHub's network. Cloud Run refuses that probe once ingress is closed, so change the probe before step 8.

To go back, unset `api_keys_upstream_enabled` and `api_cache_enabled`, and wait a day for cached copies to expire, or purge the two hosts. Then set `public_edge = false` and unset the two purge settings in one apply, which deletes the purge secret. Revoke its token in Cloudflare, and return the callers to the `run.app` URL.

## Withdrawing a dataset

With `api_cache_enabled` on, Cloudflare stores public `/v2` responses at both hosts, components excepted, so a withdrawal must purge them. Components stay out of the cache because the API does not yet purge a withdrawn one. With `public_edge` on, the takedown Job `dfo-v2-datasets-takedown` does that with a token of its own, which only its account can read. Until step 9 is applied the Job has no token, and it refuses a dataset takedown before withdrawing anything. The maintenance Job never holds the token and always refuses one.

The token needs the Cache Purge permission on the `developmentfinance.org` zone and nothing else. Cloudflare grants that permission for a whole zone, so a purge by tag also clears the production website's copies of the same version, which the next read fills again.

## What the address leaves out

- Cloudflare does not set `Origin` to one value on a GET. Its cache keys on the header, so each origin has a cached copy of its own, and a purge by tag has to reach them all.
- A request the flood limit blocks gets Cloudflare's own response, with no problem body.

- A key's daily limit is not scaled. The website sends each account's limit, 10,000 calls by default, and the API applies it whatever `DFO_V2_DAILY_LIMIT_SCALE` says. To test a raised limit, give the account more than the scaled published limit.

## Rotating the origin secret

1. Add a generation: `origin_secret_generations = ["1", "2"]`, and apply. Cloud Armor admits both.
2. Copy the new `origin_secret` from the output into `../../dfo-prod/edge`, and apply.
3. Drop the old generation, and apply.

## Checks

```bash
terraform init -backend=false && terraform validate && terraform test
```

`../../dfo-prod/edge/tests` covers the Cloudflare side, and `../apis/tests/public_address` and `../website/tests` the services' settings.

After an apply, a request sent straight to the load balancer must answer 403:

```bash
curl -s -o /dev/null -w '%{http_code}\n' --resolve api-trial.developmentfinance.org:443:<ipv4> https://api-trial.developmentfinance.org/v2
```
