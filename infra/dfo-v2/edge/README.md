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

The website and the AI service send many people's calls from a few addresses. The flood limit counts per address and the Pro plan allows no further rule, so it covers `<name>` and leaves `<name>-services` out. Cloudflare drops the headers those services prove themselves with from any request to `<name>`.

## Logs

The load balancer writes no request log, since each line would hold the query string. With `public_edge` on, Cloud Logging stores no Cloud Run request line of the API that has one. The API's own line for each request has no query, body or key. The Logpush job records the path without the query.

Cloudflare's Security Events keep the query string of a request its managed rules flag, and no setting in these roots removes it.

A production address would also need the telemetry stack's sink to leave out the same Cloud Run lines, because a sink copies them before `_Default` drops them.

## Order

Every step is applied by hand, and each one needs approval.

1. Compare `cloudflare_ipv4_ranges` with [Cloudflare's list](https://www.cloudflare.com/ips-v4), then apply this root. The address answers 403 to everyone.
2. Name the identity that applies `../../dfo-prod/edge` in `origin_secret_readers`, and apply again.
3. Set `api_address` in `../../dfo-prod/edge` to this root's `api_address` output, and apply. That creates the DNS records behind Access. Wait for the certificate to become `ACTIVE`.
4. Copy the `api_access_tokens` output of that root into Secret Manager in the v2 project, two secrets for each of the website and the AI service.
5. Deploy API and website images that read the settings below. Set `api_keys` in `../apis`, and `api_key_introspection_accounts` in `../website` to the API's runtime account.
6. Move every caller of the `run.app` URL to `https://<name>-services.developmentfinance.org`. In `../website` that is `search_api_base`, and in `../ai` `dfo_apis_url`. In both, set `apis_public_address = true`, `apis_access_secret_ids`, and `apis_id_token_audience` to `datasets_service_token_audience` in `../apis`, since the API admits a token for its `run.app` origin alone. The services then get `APIS_PUBLIC_ADDRESS`, `APIS_ID_TOKEN_AUDIENCE`, `APIS_ACCESS_CLIENT_ID` and `APIS_ACCESS_CLIENT_SECRET`, as do their Jobs that call the API.
7. Set `public_edge = true` in `../apis`. The `run.app` URL refuses outside requests from that apply on, and the application needs account authority to start.

The API's deploy workflow probes each new revision at its tagged `run.app` URL, from GitHub's network. Cloud Run refuses that probe once ingress is closed, so change the probe before step 7.

The new hosts share the zone's cache rule. A withdrawal purges them only when the v2 takedown Job holds the Cloudflare purge token (`datasets_edge_purge_token_version` and `datasets_edge_purge_zone_id` in `../apis`).

To go back, set `public_edge = false` first, then return the callers to the `run.app` URL.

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
