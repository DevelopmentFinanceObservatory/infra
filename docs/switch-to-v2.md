# Switch to v2

This is the one plan for moving dev and production from version 1 of the API to `/v2`, going back, and removing version 1 30 days later. It covers the order across `apis`, `ai`, `website`, `docs`, `sdk` and this repository. Where a step runs commands inside one service, it names the section of that service's guide that holds them.

Run it on dev first, whole, the way back included. Production follows once dev has served v2 without a fault. Names below take `<env>` as `dfo-dev` or `dfo-prod`. A dev edit is a pull request into `dev`. A production edit is a pull request into `dev` that changes `infra/dfo-prod` alone, then a release pull request into `main`.

**Owner** marks a step that waits for the owner's yes: it changes production, costs money, reaches people outside, or cannot be undone. The switch as a whole waits for the owner to clear v2.

## The order, and what holds it

Two builds go live. The **first build** serves version 1 and `/v2` side by side. The **second build** serves `/v2` alone, 30 days or more after the switch.

The settings move one service at a time. `scripts/v2-switch-order.test.sh` runs on every pull request and refuses an environment at any other combination, and an edit that moves two services at once:

| Stage | API (`v2_settings`) | Website (`website_v2`) | Assistant (`harness_v2`) |
| --- | --- | --- | --- |
| 1 | off, then mounted | off | off |
| 2 | on | off | off |
| 3 | on | kept | off |
| 4 | on | kept | on |
| 5 | on | on | on |

Website "kept" is `versions_enabled`, `components_enabled`, `component_accounts_enabled` and `visitor_tokens_enabled`, with `token_signing_key_version`. They serve component pages, their files, `/v/` links, visitor tokens and account deletion, which the v2 assistant's charts need, and they stay on for good. "On" adds the other six.

Four more checks hold the order:

| Check | What it refuses |
| --- | --- |
| `scripts/apis-settings-parity.test.sh` | An API settings map that skips a state, or differs between dev and production |
| `scripts/check-live-settings.sh`, on every plan and before every apply | Removing a v2 setting that a running image still reads |
| `v2-on.tfvars` in each `apis` root | A turn-on that leaves one of the owner's values as a placeholder, or names nobody who may run a takedown |
| Validations in `infra/stacks/website/variables.tf` | Visitor tokens without a signing key or without component accounts |

An edit counts as done when its apply has finished and its proof below has passed, not when it has merged. Merge the next one only then.

## Before the first edit

| # | Step | Proof | Owner |
| --- | --- | --- | --- |
| 1 | Every pull request under "First build" below is merged into `v2`, deployed to the v2 environment once, and retested there | The retest's report, on the commits that will be released | |
| 2 | No chart page waits on version 1: run the conversion on a fresh copy of production (`apis` `deploy/README.md`, "Map old cards and shares to components") | `map-components` counts no page left on version 1 | Yes, for the copy |
| 3 | Rehearse the way back in the v2 environment (`ai` `deploy/README.md`, "Rolling back from `/v2`") | Both directions end with the recorded settings and an empty Terraform plan | |
| 4 | Look for withdrawals that only version 1 knows. In production, read-only: `SELECT subject_id, content_version, reason, revoked_at FROM datasets.version_revocation ORDER BY revoked_at` | No row. For each row, take the same version down after step 13, with `admin takedown DATASET@VERSION --rows` (`apis` `deploy/takedown.md`), before anything reads it on `/v2` | Yes |
| 5 | Finish the website's share import: `<env>-website-share-migrate` has moved every share | Its last execution succeeded, and no execution runs. The API refuses this Job once `DATASETS_PRINCIPAL_SOURCE` is `account` (step 11), so it cannot finish later | |
| 6 | Publish the token key pair: the public JWKS to `<env>-token-verify-keys`, the private key to `<env>-token-signing-key`, a pair of its own for each environment | Both versions read `ENABLED`, and the `kid` is the same in both | Yes |
| 7 | Release this repository from `v2` to the environment's branch, with every v2 map off. Then add the people who may run a takedown to the `<env>-apis-principals` secret, under `takedown_operators` (`scripts/bootstrap-principals.sh edit`). The order matters: a branch whose `infra/modules/principals-secret/schemas.json` lacks that key refuses every plan of the `apis` stack once the secret holds it | Every root plans and applies, and a plan of the `apis` root passes again after the secret's edit | Yes |

Have these on their release branches, green, before step 8: the client libraries' release, merged and tested but not published; the notice and its date; the docs corpus for v2; the owner's values for `infra/<env>/apis/v2-on.tfvars`.

## Turn v2 on

Freeze merges to the released branch of `ai`, `website` and this repository from step 9 to step 19, apart from the steps themselves. An apply of the `ai` stack while the assistant is closed opens it again.

| # | Step | Proof | Undo |
| --- | --- | --- | --- |
| 8 | Release the API's first build with every v2 setting off. Before the first deploy that applies migrations 1016 and 1017, pause the maintenance schedules by hand, and resume them after. Then, in production, bring up the question parser in an edit of its own (`infra/dfo-prod/apis/README.md`, "Search query parser") | The reply header `x-dfo-commit` names the release, `/api` answers as before, `/v2` answers 404. The logs show a question read by `parser:` | Roll back the release (`apis` `deploy/README.md`, "Roll back"). Open until step 11: after it, the first version the website pins is stored under its account, and `migrate --verify-compatible` refuses an image that cannot read that (`account_pin_principals`) |
| 9 | Release the website's first build with every switch off. On Cloud Run it sends its service account's token beside the shared secret, which step 11 needs. The serving assistant must first be a build that does two things. It takes `authored`, which this website sends when a reader signs in and goes on with a conversation (`authored: Authored` in `services/harness/src/harness/wire/requests.py`). It sends the same token (`service_token_headers` in `packages/common/src/common/apis/client.py`). Where the environment's does not, release the assistant's `dev` with both first. The weekly replay probe (`IdTokenAuth` in `analytics`, `src/dfo_analytics/replay/apis.py`) must be a build that sends the token too | The site and Studio work as before, and `/v2` on the site answers 404. The assistant's commit holds both names, and the probe's image holds `x-dfo-service-token` | Redeploy the previous image. Open until step 11, which must be undone first: an image without the token has no rights once the API decides by account |
| 10 | API setting, on its own: `datasets_service_token_audience` in `infra/<env>/apis/env.auto.tfvars`. The API goes on deciding by the shared secrets and logs what each service account would be allowed (`infra/dfo-prod/apis/README.md`, "Workload grants"). Read a day of requests, with a refreshed chart, a new chart and a new share among them, and one run of the replay probe (Mondays at 06:00 UTC, or started by hand) | In the API's request log, `principal_account_grants` holds every grant in `principal_grants` on each line where that is not empty, for the website, the assistant and the probe (`verify`). Step 11 moves the decision to the accounts, so a client without its token would then lose refreshes, saved versions, first-party charts and the weekly check of stored charts | An edit that removes it |
| 11 | API settings, first edit: copy `infra/<env>/apis/v2-on.tfvars` into `env.auto.tfvars`, with `DFO_V2_DEFINITION_ROWS`, `DFO_V2_IDENTITY` and `DFO_V2_LIVE_SLOT_PASS` `"false"`. Set `datasets_backfill_reads_ai_frames` to `true` | `GET /v2` answers 200, and `POST /v2/components` without a visitor answers 401 | An edit that sets the map off. It does not reopen step 8's way back once the website has pinned a version |
| 12 | Bring version 1's data across: `admin load-id-map`, `admin migrate-pins`, `admin prove-ops --map`, `reconcile-slot-holds`, and the dry run of `admin repair-definition-rows` (`apis` `deploy/README.md`, "Identity map", "Pinned versions" and "The identity version 2 setting") | Each exits 0. The repair reads `rewritten` 0 and `deleted` 0, and the hold run `failed` 0 | None: from the first stored row the API cannot go below `/v2` |
| 13 | API settings, second edit: the three settings on. Run the six checks of "The identity version 2 setting" first, and `reconcile-slot-holds` again after | `identity_setting` prints both settings `true` on the service, the worker and the Job. A question to `POST /v2/search/resolve` answers 200 | An edit to the closed state, `DFO_V2_IDENTITY` `"false"`, which stops new definitions |
| 14 | A second API release that hides withdrawn data, so that a takedown always has a release to go back to (`apis` `deploy/takedown.md`, "A way back before the first takedown"). Make no takedown before it. Then run `admin write-names`, for the versions step 12 kept | Its source holds `HONOURS = "withdrawn_contents_in_every_unit"`. The job exits 0 | Roll back to step 8's release |
| 15 | Website settings, kept: the four switches and `token_signing_key_version` | `POST /api/guest` without an origin answers 403 `cross_origin`. A signed-in account can still be deleted | An edit that removes the four. After an account has been moved or deleted, leave them on |
| 16 | Assistant settings: all three switches of `harness_v2`. The serving assistant ignores them. They must be on before the v2 image serves: without `V2_COMPONENTS_ENABLED` it marks each conversation it opens as converted, for good | The three `V2_*_ENABLED` variables are on `<env>-ai`, and Studio works as before | An edit that removes the map, while the previous image serves |
| 17 | Release the assistant's first build (`apis` `deploy/README.md`, "Cited frames"): first pass with Studio open; close it; second pass and gate; approve the deploy; reopen. Studio is closed for about 30 minutes. The release pull request deletes `.github/v2-hold`, whose check fails any other pull request that brings the build to `dev` or `main` | The gate exits 0. The new revision holds all traffic. A new chart of a signed-in user logs `POST /v2/components` 201 | Before the deploy: reopen, nothing is lost. After it: "Go back" below |
| 18 | `admin write-names` again, for the versions step 17 imported. Set `datasets_backfill_reads_ai_frames` to `false`. Then `admin map-components --drain`, dry run first | Each exits 0, and no page is left waiting on version 1 | None needed: old links keep working at each point |
| 19 | Website settings, on: the other six switches | A question on the site logs `POST /v2/search/resolve`. A download, a share and the graph explorer work | An edit back to kept |
| 20 | The same day: publish the libraries, deploy the v2 docs corpus, publish the notice, and set `v1_route_notices` for all six groups in `infra/<env>/website/env.auto.tfvars` | A call to `/api/v1` carries `Deprecation` and `Sunset`. The published library answers a question | Notices: an edit. A published library version stays published |

Steps 8 to 20 need the owner in production.

The two edits of steps 15 and 19, written out:

```hcl
token_signing_key_version = "<version of <env>-token-signing-key>"
website_v2 = {
  versions_enabled           = true
  components_enabled         = true
  component_accounts_enabled = true
  visitor_tokens_enabled     = true
  # Step 19 adds these six.
  search_enabled                    = true
  studio_seed_enabled               = true
  graph_enabled                     = true
  download_citations_enabled        = true
  component_share_writes_enabled    = true
  component_share_redirects_enabled = true
}
```

And step 16, in `infra/<env>/ai/env.auto.tfvars`:

```hcl
harness_v2 = {
  graph_enabled        = true
  presentation_enabled = true
  components_enabled   = true
}
```

## Watch

For the first day, read every hour, then daily until version 1 goes:

| Signal | Where | Act when |
| --- | --- | --- |
| Failed answers and answer times of `/v2` | The request log of `<env>-apis` | More than 1 in 100 answers is a 5xx, or a tenth of the answers take over twice the time measured in the retest |
| Studio charts refused | `POST /v2/components` with a 4xx on `<env>-apis` | Any run of 400 or 401 from the assistant: a token or a setting is missing |
| Search failures | The alert "Search failing on the apis service" | It opens |
| Withdrawn data | The alerts `withholding_failed` and `withdrawn_datasets_stale` | Either opens |
| Library shares | `<env>-website-library-share-check` | It fails |
| Who still calls version 1 | `/api/v1` and `/api` calls by route in the analytics, with `/v2` counted beside them | Before step 25: write to holders of keys that still call it |

## Go back

The way back moves the readers and leaves the API and its data where they are. It takes about 30 minutes, with Studio closed for most of it. Nothing written on v2 is lost.

| # | Step | Proof |
| --- | --- | --- |
| 21 | Website settings from on to kept. This alone takes v2 search, downloads and new pages away | A question on the site logs `POST /api/search/resolve` on the API |
| 22 | If the assistant is at fault too: close it, restore its conversations, drop the triggers, serve the previous image by digest, reopen (`ai` `deploy/README.md`, "Rolling back from `/v2`"). Leave `harness_v2` on: the previous image ignores it, and a later return needs it | The job reports each conversation restored or already written to. A chart is made and opens |
| 23 | Keep the API's image and every setting. Freeze pushes to the website's released branch, since the next one deploys over this state | Component pages, `/v/` links and account deletion work |

For seven days after a conversation is converted it can be put back in full. After that it opens as one started on v2 does: its text and charts are there, and the unit switch is not. "Going back from v2" in the website's `docs/development.md` lists what readers lose.

To return, do step 22 in reverse as the same section says, then step 19.

## Remove version 1

At least 30 days after step 20. From step 26 there is no way back to version 1's readers without first restoring an API image that serves version 1.

| # | Step | Proof | Undo |
| --- | --- | --- | --- |
| 24 | Before anything is released: no caller but known ones uses `/api/v1`; no page waits on version 1; `admin backfill-frame1` has finished; no `v2_version` row lacks `rows_sha256`; each `version_withdrawn` line in the logs is explained; the analytics replay probe reads `/v2` instead of version 1 routes | Each count is 0, and the probe passes against `/v2` | |
| 25 | Let the API check API keys: apply `api_keys` in the `apis` root first, then `api_key_introspection_accounts` and `V2_API_KEYS_UPSTREAM_ENABLED` in the `website` root. The website sends a reader's key on to the API only while that setting is on. Sent to an API without `api_keys`, every keyed call answers 401 | A keyed question answers 200, and is counted once | An edit that turns the website's switch off, then the API's |
| 26 | Release the second build, one service at a time: website, assistant, API. Check the previous step's proof before each | `/api/v1` answers 410 with a pointer, `/v2` works on the site, in Studio and in both libraries | Undo the API first, then the assistant, then the website, each to its first-build release with its settings unchanged |
| 27 | Point the takedown Job at the API's image (`apis` `deploy/takedown.md`), then merge the edit that removes the v2 settings from this repository | `scripts/check-live-settings.sh` passes on every plan. It refuses while any running image still reads one | Revert the edit |

## Pull requests

Every pull request of the first build merges into `v2` in one batch with one deployment, since a merge into `v2` of `ai` or `website` redeploys the test environment. Pull requests of the second build wait until the first build is tested there.

| Repository | First build | Second build |
| --- | --- | --- |
| apis | [#1298](https://github.com/DevelopmentFinanceObservatory/apis/pull/1298), [#1343](https://github.com/DevelopmentFinanceObservatory/apis/pull/1343), [#1359](https://github.com/DevelopmentFinanceObservatory/apis/pull/1359), [#1367](https://github.com/DevelopmentFinanceObservatory/apis/pull/1367), [#1369](https://github.com/DevelopmentFinanceObservatory/apis/pull/1369), [#1375](https://github.com/DevelopmentFinanceObservatory/apis/pull/1375), [#1382](https://github.com/DevelopmentFinanceObservatory/apis/pull/1382), [#1384](https://github.com/DevelopmentFinanceObservatory/apis/pull/1384), [#1386](https://github.com/DevelopmentFinanceObservatory/apis/pull/1386) | [#1344](https://github.com/DevelopmentFinanceObservatory/apis/pull/1344) and what is stacked on it |
| ai | [#635](https://github.com/DevelopmentFinanceObservatory/ai/pull/635), and into `dev` the change that sends the service token, before step 9 | [#595](https://github.com/DevelopmentFinanceObservatory/ai/pull/595) and its stack, up to [#634](https://github.com/DevelopmentFinanceObservatory/ai/pull/634) |
| website | [#559](https://github.com/DevelopmentFinanceObservatory/website/pull/559) | [#542](https://github.com/DevelopmentFinanceObservatory/website/pull/542), [#556](https://github.com/DevelopmentFinanceObservatory/website/pull/556), [#558](https://github.com/DevelopmentFinanceObservatory/website/pull/558); [#548](https://github.com/DevelopmentFinanceObservatory/website/pull/548) and [#549](https://github.com/DevelopmentFinanceObservatory/website/pull/549) for step 25 |
| docs | [#79](https://github.com/DevelopmentFinanceObservatory/docs/pull/79), [#80](https://github.com/DevelopmentFinanceObservatory/docs/pull/80) | |
| analytics | [#93](https://github.com/DevelopmentFinanceObservatory/analytics/pull/93), before step 19, and into `main` the change that sends the probe's service token, before step 9 | The replay probe on `/v2`, before step 24 |
| sdk | [#139](https://github.com/DevelopmentFinanceObservatory/sdk/pull/139), published at step 20 | |
| infra | This plan and its checks, released at step 7 | [#393](https://github.com/DevelopmentFinanceObservatory/infra/pull/393) for step 25, [#402](https://github.com/DevelopmentFinanceObservatory/infra/pull/402) for step 27, and [#395](https://github.com/DevelopmentFinanceObservatory/infra/pull/395), which must keep the `sweep-export-claims` schedule: the second build still uses it |

The release pull requests from `v2` conflict with `main` in `apis`, `website` and this repository, so each is prepared and tested ahead of its step.

## Open decisions

Each belongs to the owner and holds the step beside it:

- The date of the switch, and with it the date in the notice (step 20).
- When `GET /v2` stops saying `stability: preview`. The 180 days' notice of a breaking change starts then (step 20).
- How many charts a day an address may make without signing in: `guest_issue_daily_max` is 50 in production, 5 by default in dev and 500 in the v2 environment (step 15).
- The warm instance of the question parser, about $39 a month (step 8).
