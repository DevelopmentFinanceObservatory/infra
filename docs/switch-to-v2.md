# Switch to v2

This is the one plan for moving dev and production from version 1 of the API to `/v2`, going back, and removing version 1 at least 30 days later. It covers the order across `apis`, `ai`, `website`, `docs`, `sdk`, `analytics` and this repository. Where a step runs commands inside one service, it names the section of that service's guide that holds them.

`<env>` is `dfo-dev` or `dfo-prod`. A dev edit is a pull request into `dev`. A production edit is a pull request into `dev` that changes `infra/dfo-prod` alone, then a release pull request into `main`.

**Owner** marks a step that waits for the owner's yes: it changes production, costs money, reaches people outside, or cannot be undone. The switch as a whole waits for the owner to clear v2. In production every step from 6 on needs the owner, who alone can approve and run them all.

## Environments and time

| Part | Where | Time (estimate) |
| --- | --- | --- |
| Steps 1 to 5 | Once, before dev starts. Step 5 in each environment | |
| Steps 6 to 20 | Dev, then production | Four working days and a morning for both, after steps 1 to 7 ([Timetable](#timetable)) |
| Steps 21 to 23 and the return | The v2 environment before dev starts (step 3), then dev, beside production's steps 11 to 14 | 4 hours on dev |
| Steps 24 to 26 | Dev, then production, once production has served v2 for 30 days | |
| Steps 27 and 28 | Once, after both. They change every environment | |

Production gets its first release when every line of [Test dev](#test-dev) and of the [product tests](product-tests.md) has passed on dev, on the commits that production will end with. Production serves two API commits, and they differ in no source file, so the tests count for both. Merges are frozen until step 20 is done.

Every pull request of the first build is in `v2`, and [Go or no-go](#go-or-no-go) has passed, before anything goes to `dev`.

Dev's branches move on before production follows, so three releases need care:

- `apis`: production's step 8 releases the commit that dev served from its step 8 to its step 14, and production's step 14 the later one. The two differ in `uv.lock` alone ([#1188](https://github.com/DevelopmentFinanceObservatory/apis/pull/1188)). Write both down on day 1, and make each release branch from its commit.
- `ai`: production's step 9 releases a fixed commit of `dev`, the last one before dev's step 17, with `authored` and the service token. From that step `dev` is the v2 assistant, which fails against an API with `/v2` off. Write that commit in the release pull request of dev's step 17, and make the release branch from it. It ships after production's step 8 and not earlier: it sends fields, such as `leave_out` in a sum, that version 1's API in production does not take. Dev proves the pair, since the same commit serves there with the API's first build from step 8 to step 17.
- `analytics`: release the changes that [step 9](#step-9-service-tokens) names before production's step 8. The usage reports and the replay probe read production alone, so dev and the v2 environment need none of them and prove none of them.

Merge nothing of the second build into any `v2` branch until production has finished step 20. Production's step 17 runs the v2 environment's assistant image, which must match the release commit.

## Timetable

Times are estimates, from the deployments and applies of November and December 2026, the trial on a copy of the v2 environment, and the last copy of production. An edit in production takes about 45 minutes: two pull requests, a plan, and an approved apply. On dev it takes about 15.

| Day | Where | Steps |
| --- | --- | --- |
| Before | Dev, then production | 6 and 7, and the changes to `analytics` that step 9 names |
| 1, a Friday | Dev | 8 to 20, about 10 hours. After step 11 and before step 12, take the off map and step 11 again, since production's undo is the same. What does not fit in the day moves to the next, and the tests after it. After step 10 and before step 11, [check version 1 with v2 off](#step-10-check-version-1-with-v2-off), and run production's pairing check of step 8, since step 14 replaces the commit that it needs. At the end, open the two pages of line 7, and have a person sign in for the [product tests](product-tests.md). Their scripts run over the weekend |
| 2, Monday | Dev | [Test dev](#test-dev), about 6 hours. Beside it, a person's part of the product tests, about 2.5 hours |
| | Production | After the tests and the owner's yes: 8 to 10, about 3 hours. The catalogue is built and the log of step 10 runs overnight |
| 3, Tuesday | Production | 11 to 14, about 5 hours. The public sees no change |
| | Dev | The way back and the return, about 4 hours, then lines 1, 5 and 6 of [Test dev](#test-dev) again. Production's step 15 waits for that |
| 4, Wednesday | Production | 15 to 19, about 6 hours, with step 17 in a quiet hour of the morning |
| 5, Thursday morning | Production | 20, once the night's Jobs have passed |

A fault that dev's tests find moves production by the time that its repair and the repeated lines take, a day for most. The scripts of the product tests take about 8 hours, so when they cannot run over the weekend, production starts a day later.

Readers are on v2 about two days after dev's tests. Dev serves v2 over a weekend before them, and two working days follow step 19.

Production's steps 8 to 10 do not run beside dev on day 1. That would save a day, and would give version 1's readers a changed engine before dev has tested it under load and on old content.

Nothing shortens the days safely:

- Steps 11 to 19 in production are about 11 hours of work, most of it data commands and their proofs.
- The origin catalogue of step 8 can take two hours. It runs beside steps 9 and 10, and must end before step 11.

### Where to stop

A stop is a point where the next step waits for a proof. Joining edits removes none of these. The nights are production's, and dev goes on the same day:

| Stop | Why it stays |
| --- | --- |
| Before production's step 8 | Dev's tests, the product tests among them, decide whether production starts |
| Before step 11 | It ends the way back to the API without `/v2`. Every part of step 10's proof has passed, the new catalogue is there, and the backup is taken. The night before it also shows callers that run on a schedule |
| In step 12, after each dry run | A fault stops the step, as [What the owner approves](#what-the-owner-approves) defines it |
| After step 14, one night | The first scheduled Jobs run on v2 data before the public sees any. The switch can wait here for days |
| Before step 17 | The way back has been practised on dev with accounts, and step 19 can end the same day |
| In step 17, at the gate | After the deploy, going back needs the restore of conversations |
| In the edit of step 19, between the API and the website | The website's apply moves the readers. First check that downloads on the API work. If not, reject the website's apply, merge a revert of the edit, then `main` into `dev` with a merge commit, as in step 21. Apply nothing else to the `website` stack until then, because `main` has its switches |
| Before step 20, one night | The notice and the libraries reach people outside and cannot be taken back |

Do not stop for a night between steps 11 and 14, or between steps 17 and 19.

### What the owner approves

The owner decides three things, each once and in writing:

| When | Decision | What the owner looks at |
| --- | --- | --- |
| Before day 1 | The money and the limits under [Open decisions](#open-decisions) | The results of step 1 |
| Before production's step 8 | The go for steps 8 to 19, with the leave to go back at any time | Dev's tests, the product tests with the pictures of both sites, the list of figures that differ between `/api` and `/v2` with the reason for each, and the list of what stays behind on the copy. From step 11 the API without `/v2` cannot return, and at step 15 `/v2` opens to the public |
| Before production's step 20 | The words of the notice and the date on which version 1 ends | The notice |

Removing version 1, and each erasure of text, are later decisions of their own.

**What stays behind.** Some old cards, shares, pins and calculations cannot move to `/v2`. They keep working while version 1 serves, and step 24 brings more across. Two losses come earlier. A conversation that cites a dataset which `/v2` refuses loses its readings when it is converted, at step 18 or when its reader opens it after step 17. A card that was never shared keeps its data for 30 days alone. So steps 12, 17 and 18 stop for a fault alone: an outcome at which `apis` `deploy/README.md` says to stop, an outcome that the copy of step 2 did not show, or a count far above the copy's that its lines do not explain. On dev, compare with a dry run on dev. The commands accept an outcome as a whole and remember nothing, so read each dry run's lines and give the same options again.

With the go, the owner accepts the conversations that lose readings, as the copy counts them. Before step 24 the owner accepts the rest on the lines of that day: each live share that will stop updating by name, and the others by count. Cards and snapshots keep their stored figures. Links to the pins and calculations that stay stop at step 26, except for stored files. Keep the list out of pull requests, since an id opens its share.

Everything else is a proof that the operator checks and writes beside the step. The operator asks the owner again only for a row of step 4 whose withdrawal is in doubt, a caller key that Terraform did not make, or a fault whose cause is not known.

GitHub asks for about 30 approvals all the same, from the owner or another member of the `release` team: three for each settings edit (the plan, the merge, and the apply), and two for each release (the merge and the deployment). At each, look at three things:

- The commit is the one in the plan's record, and the proof of the step before is written down.
- For a settings edit, the plan started after the previous apply had finished, and names only the lines of the edit. The apply makes a plan of its own after the approval, so the operator reads that one too. Merge no edit while another waits or applies.
- For a release of `apis`, `ai` or `website`, the pull request is not a draft, is up to date with `main`, has CI green on its head, and holds the comment of an independent review. Nothing else enforces this: `main` has no required check in these three, and their push to `main` deploys.

Pull requests opened under the owner's login need no second person. GitHub takes no approval from an author, and the `main` ruleset lets the owner merge such a pull request without one (`MAIN_BYPASS_USER` in `scripts/setup-github-repos.sh`). In this repository that merge passes over the required checks too, so look first that `Checks passed` and `Prod changed stacks planned` are green on the head. The deployment and apply approvals stay, and the owner can give them. Another member of the `release` team can review the pull requests and give the same approvals when the owner is away.

### Prepare before day 1

On the v2 environment, with the commits that will be released:

- Pass the lines of [Test dev](#test-dev) that it can run, so that dev confirms and does not discover. Walk the [product tests](product-tests.md) once too: on its site where their last column says so, and the rest on a local copy. The v2 environment has no sign-in, no Library, no release approval, no conversation erasure Job, no schedule for the Library share check, and other limits.
- Take the readings of [What a week on dev would show](#what-a-week-on-dev-would-show).

Ready and green, for both environments:

- The release pull requests of steps 8, 9, 14 and 17, with their conflicts resolved. Step 14 needs its own commit, chosen ahead.
- The six settings edits as branches, each on top of the one before: step 10, step 11, step 13, steps 15 and 16, steps 18 and 19, and step 20. Step 11 needs the digest that serves from step 8, so give it a stand-in until then. Run `scripts/v2-switch-order.test.sh` and `scripts/apis-settings-parity.test.sh` on each, with `V2_SETTINGS_BASE` set to the commit before it.
- The docs corpus, the libraries' release, and the notice.
- The edit of step 21, as a pull request straight into `main` with the website's line alone. Open and plan it after step 19, and bring it up to date with a new plan after step 20 and every later merge into `main`. Without it, going back waits about 45 minutes for an edit.

In each environment, before step 8, ask `/api` the questions of [step 10's check](#step-10-check-version-1-with-v2-off) and keep the figures. Save also the addresses and figures of what version 1 made: two conversations, every live share, twenty cards at random, a snapshot, a Library page, a link to a version, and a file address. On dev take also pictures, at 1440 and 390 px, of the pages that the [product tests](product-tests.md) cannot open on production. Line 6 and those tests compare them. An address opens its share, so keep the list out of pull requests.

From the owner, in writing:

- The values of `v2-on.tfvars`, the size of the servers, and the date in the notice.
- The hours when the owner can approve.

## The order, and what holds it

Two builds go live. The **first build** serves version 1 and `/v2` side by side. The **second build** serves `/v2` alone.

The settings move one service at a time, with the exceptions below. `scripts/v2-switch-order.test.sh` runs on every pull request and refuses an environment at any other combination, and any other edit that moves two services at once:

| Stage | API (`v2_settings`) | Website (`website_v2`) | Assistant (`harness_v2`) |
| --- | --- | --- | --- |
| 1 | off, then mounted | off | off |
| 2 | on | off | off |
| 3 | on | kept | off |
| 4 | on | kept | on |
| 5 | on | on | on |

Stages 3 and 4 may come in one edit, because the assistant that serves until step 17 ignores its switches. The API's `DFO_EMIT_V2_PATHS` comes on with stage 5, in one edit, and a revert takes both back. `apply.yml` applies the `apis` stack first. In production the website's apply then waits for an approval of its own. Any other way back takes one service at a time.

Website "kept" is `versions_enabled`, `components_enabled`, `component_accounts_enabled` and `visitor_tokens_enabled`, with `token_signing_key_version`. They serve component pages, their files, `/v/` links, visitor tokens and account deletion, which the v2 assistant's charts need, and they stay on for good. "On" adds the other six.

Four more checks hold the order:

| Check | What it refuses |
| --- | --- |
| `scripts/apis-settings-parity.test.sh` | An API settings map that skips a state, or differs between dev and production |
| `scripts/check-live-settings.sh`, on every plan and before every apply | Removing a v2 setting that a running image still reads |
| `v2-on.tfvars` in each `apis` root | A turn-on that leaves one of the owner's values as a placeholder, or names nobody who may run a takedown |
| Validations in `infra/stacks/website/variables.tf` | Visitor tokens without a signing key or without component accounts |

An edit counts as done when its apply has finished and its proof below has passed, not when it has merged. Merge the next one only then.

## Go or no-go

Step 1 passes when each line below does, on the commits that will be released and on the servers that production will run. Step 2 gives the last two. Write each result with its commit and date in the release pull request of step 8.

The v2 environment differs from production in ways that change these results. Before the tests, with the owner's yes, set there:

- The API servers that the owner chooses for production: `apis_cpu`, `apis_memory`, `apis_min_instances`, `apis_max_instances`, `apis_max_request_concurrency`, `apis_cpu_always_allocated` and `warm_before_ready`. The v2 environment and dev have 1 processor and 4 GiB, production 2 and 8. Two analysis renders at once need more than 4 GiB, so a server of 4 needs a lower memory limit for each render. Before step 8, dev and production take the values that passed, in an edit of their own. Prove it with `gcloud run services describe`, since production's 160 requests for each server stand in no file.
- `max_connections` of the database, before more API servers. With five servers the connection pools can hold 215 connections at most, and with ten 275 (`infra/stacks/platform/main.tf`). Production allows 400, dev and the v2 environment 300. A rollout under full load can hold up to 120 more with ten, while the old servers finish their requests. A change restarts the database, so make it in an edit of its own before the one that adds servers.
- `DFO_V2_DEFINITION_ROWS` and `DFO_V2_LIVE_SLOT_PASS` on, each after its Job (`infra/dfo-v2/apis/README.md`, "Settings that need a Job run first"). Otherwise dev is the first place that runs them.

Two differences stay, so write them beside the results:

- The v2 environment reads dev's graph server, which has half of production's processors and memory, one instance against two, and a tenth of its Spanner units. Speed and load come out worse than in production, and a load test slows dev.
- Its daily limits are 100 times production's (`DFO_V2_DAILY_LIMIT_SCALE`), with 500 new guests a day for an address against 50. No test there shows when production refuses a caller.

| Test | Pass mark |
| --- | --- |
| The 509 test questions, asked of `/api` and `/v2` | `/v2` answers each one that `/api` answers. No `503` without a cause. The figures are the same, or the difference has a written reason |
| The 55 Studio questions, one with a part that fails | Each answers, and the failed part says so |
| Component pages: create, edit, share, history, withdraw, restore | Each works with tokens signed by hand, since nobody can register or sign in on the v2 environment (`infra/dfo-v2/website/README.md`). Lines 3, 4 and 11 of [Test dev](#test-dev) prove guests, accounts and the deletion of an account in a browser |
| A takedown of one wrong row, from the guide alone | The figure is gone from `/api` and `/v2`, and the run exits 0 |
| Load: 120 questions a minute | No refusal, and memory stays under its limit |
| Speed | Median and 95th percentile recorded for `/api` and `/v2`. The owner accepts any that is slower on `/v2` |
| The switch and the way back | Both rehearsed whole in the v2 environment, and timed |
| Conversion on a fresh copy of production | Conversations: `unconverted` 0. Charts: the proof of step 2. Owners of shares: the proof in that section |
| Way back on that copy | Each conversation converted and not written to since is restored |

## Before the first edit

| # | Step | Proof | Owner |
| --- | --- | --- | --- |
| 1 | Merge every pull request under "First build" below into `v2`, deploy to the v2 environment once, and run the tests above | No open pull request into `v2` lacks a recorded decision: first build, second build, or closed. No finding marked as blocking the release is open. Every line above passes | |
| 2 | Convert a fresh copy of production ([Old cards and shares](#old-cards-and-shares)) | The proof in that section | Yes, for the copy and for what stays |
| 3 | Rehearse the way back and the return, steps 21 to 23 and "To return", in the v2 environment on the commits that will be released, with a clock (`ai` `deploy/README.md`, "Rolling back from `/v2`"). Nobody can sign in there, so dev repeats it with accounts on day 3 | Each direction ends with the recorded settings and an empty Terraform plan. A conversation made without an account opens after each. The copy of step 2 shows that all its conversations can be restored | |
| 4 | Look for withdrawals that only version 1 knows. In production, read-only: `SELECT subject_id, content_version, reason, revoked_at FROM datasets.version_revocation ORDER BY revoked_at` | The rows are listed. Take each down on `/v2` between steps 14 and 15: `admin takedown DATASET@VERSION --reason ... --serving ...`, then `admin withhold-rows` (`apis` `deploy/takedown.md`). With any row found, step 8 has no way back | Yes |
| 5 | Finish the website's share import: `<env>-website-share-migrate` has moved every share | Its last execution succeeded, and no execution runs. The API refuses this Job once `DATASETS_PRINCIPAL_SOURCE` is `account` (step 11) | |
| 6 | Release this repository from `v2` to the environment's branch, with every v2 map off ([Step 6](#step-6-release-this-repository)) | Every root plans and applies, also after the edit of the principals secret. `Checks passed` is a required check on `dev` and `main` | Yes |
| 7 | Publish the values of the secrets that step 6 created: the public JWKS to `<env>-token-verify-keys` and the private key to `<env>-token-signing-key`, a pair of its own for each environment. In production also the Cache Purge token to `dfo-prod-cloudflare-datasets-purge` | Each version reads `ENABLED`, and the `kid` is the same in both keys | Yes |

Have these on their release branches, green, before step 8: the client libraries' release, merged and tested but not published; the notice and its date; the docs corpus for v2; the owner's values for `infra/<env>/apis/v2-on.tfvars`. `datasets_takedown_image` alone waits for step 11: it is the digest that serves since step 8.

### Step 6: release this repository

In this order:

1. For production's `ai` root, create the secret `dfo-prod-ai-typesafe-api-key`, or set `jev_key_enabled = false`. The plan fails without either.
1. Check whether the plan-rewrite Job exists in the environment outside Terraform's state. If it does, import it first.
1. Keep the DCP image pin that the environment's branch holds.
1. Merge and apply. The five alerts of `v2_alerts.tf` start here. Google charges for alerts from September 2027 at the earliest, about $2 a month for these five in each environment.
1. Add the people who may run a takedown to `<env>-apis-principals`, under `takedown_operators` (`scripts/bootstrap-principals.sh edit`). A branch whose `infra/modules/principals-secret/schemas.json` lacks that key refuses every plan of the `apis` stack once the secret holds it.
1. Run `scripts/handoff.sh <env> ai` and `scripts/handoff.sh <env> website`, which give both repositories the names of the new Jobs. The website's release of step 9 stops without its own, and the assistant's deploy of step 17 moves its maintenance Jobs to the v2 image only with theirs. Wait until every stack has applied, since the first one also reads an output of the `apis` stack.
1. Run `scripts/setup-github-repos.sh`, read its dry run, then `--apply`. It makes `Checks passed` required, so that a refused order cannot merge. It converges the rules, environments and default branch of every repository, so read all of it.

## Turn v2 on

Freeze merges to the released branches of `apis`, `ai`, `website` and this repository from step 8 to step 19, apart from the steps themselves. A push to `main` of `apis` deploys production. An apply of the `ai` stack while the assistant is closed opens it again. An urgent fix branches from the released commit, goes in between two steps and never while the assistant is closed, and is merged back into `dev` and `v2` the same day.

| # | Step | Proof | Undo |
| --- | --- | --- | --- |
| 8 | Release the API's first build with every v2 setting off ([Step 8](#step-8-release-the-api)) | `x-dfo-commit` names the release, `/api` answers as before, `/v2` answers 404. In production the assistant that serves makes a chart | Roll back the release (`apis` `deploy/README.md`, "Roll back", and in production "Roll back a target without dfo_data_tools", which is done by hand). After step 9, undo that first, the assistant included. Open until step 11, and never open if step 4 found a row |
| 9 | Release the website's first build with every switch off. First have the serving assistant and the replay probe on builds that send the service token ([Step 9](#step-9-service-tokens)) | The site and Studio work as before, and `/v2` on the site answers 404. The assistant and the probe hold the names that the section gives | Redeploy the website's previous image, then the assistant's. Open until step 11, which must be undone first |
| 10 | API settings, before any v2 setting: `datasets_service_token_audience` in `infra/<env>/apis/env.auto.tfvars`, and in production the question parser's image in `parser_service`. The API goes on deciding by the shared secrets and logs what each account would be allowed (`infra/dfo-prod/apis/README.md`, "Workload grants"). Then make each kind of call once: a new chart, a saved version, a refreshed chart, a new share, and the Library share check, started by hand. In production, start also the replay probe, and read the log of the whole night | On each log line where `principal_grants` is not empty, `principal_account_grants` holds every grant in it, for the website, the assistant and the probe (`verify`). Each kind of call is in the log, and one that is missing has not passed. The Library share check holds no grant, so its run has only to succeed. In production the log shows a question read by `parser:`. Version 1 passes [its check](#step-10-check-version-1-with-v2-off) | An edit that takes out the audience. To take out the parser as well: `infra/dfo-prod/apis/README.md`, "Search query parser" |
| 11 | API settings, first edit: copy `infra/<env>/apis/v2-on.tfvars` into `env.auto.tfvars`, with `DFO_V2_DEFINITION_ROWS`, `DFO_V2_IDENTITY`, `DFO_V2_LIVE_SLOT_PASS` and `DFO_EMIT_V2_PATHS` `"false"`. Set `datasets_backfill_reads_ai_frames` to `true` | `GET /v2` answers 200, and `POST /v2/components` without a visitor answers 401 | An edit that sets the map off, until step 12. It closes `/v2` on the API and keeps the build. The API without `/v2` cannot return: within minutes `recover` writes the first `/v2` records, for old cards and deleted shares, and the rollback check then refuses every older build. From step 12 `recover` moves live shares to `/v2` versions, which `/api` refuses to show with the map off |
| 12 | Bring version 1's data across ([Step 12](#step-12-bring-the-data-across)) | The counts in that section | None. A fault is mended by a new release |
| 13 | API settings, second edit: the first three of those settings on. `DFO_EMIT_V2_PATHS` waits for step 19, since it writes `/v2` links into downloads, and they answer 404 until step 15. Run the six checks of "The identity version 2 setting" first, and `reconcile-slot-holds` again after (`apis` `deploy/README.md`) | `identity_setting` prints both settings `true` on the service, the worker and the Job. A question to `POST /v2/search/resolve` answers 200. | An edit to the closed state, `DFO_V2_IDENTITY` `"false"`, which stops new definitions |
| 14 | A second API release, from another commit, so that a takedown always has a release to go back to (`apis` `deploy/takedown.md`, "A way back before the first takedown"). Hold [#1188](https://github.com/DevelopmentFinanceObservatory/apis/pull/1188) back for it, which changes no source file. Then run `admin write-names`, for the versions step 12 kept, and take down the rows of step 4 | Two different commits have served, and the guide's check prints seven `ok` lines for each. `write-names` exits 0. No origin catalogue build is running, and the current one is published | Roll back to step 8's release |
| 15 | First check that the site and the API name a caller by one key ([Step 15](#step-15-one-caller-key)). Then, in one edit with step 16, website settings, kept: the four switches and `token_signing_key_version`. This opens `/v2` to the public: search, builds and files. It stays open after step 21 | `GET /v2` on the site answers 200. `POST /api/guest` without an origin answers 403 `cross_origin`. A signed-in account can still be deleted | In an emergency alone, an edit that removes the four. The first start with these switches is recorded for good and closes the undo of step 9 and the off map of step 11: without them account deletion stops. After an account has been moved or deleted, leave them on |
| 16 | In the edit of step 15, assistant settings: all three switches of `harness_v2`. The serving assistant ignores them. They must be on before the v2 image serves: without `V2_COMPONENTS_ENABLED` it marks each conversation it opens as converted, for good | The three `V2_*_ENABLED` variables are on `<env>-ai`, and Studio works as before | An edit that removes the map, while the previous image serves. Undo it before step 15 |
| 17 | Release the assistant's first build ([Step 17](#step-17-release-the-assistant)). Studio and `/mcp` are closed for as long as the rehearsal took, 30 to 45 minutes. Start with four hours left in the day | The gate exits 0. The new revision holds all traffic. A new chart of a signed-in user logs `POST /v2/components` 201 | Before the deploy: reopen, nothing is lost. After it: "Go back" below |
| 18 | At once after the reopen: `admin write-names`, then convert the stored conversations and the old cards ([Step 18](#step-18-convert-what-is-stored)). The edit of step 19 follows | `write-names` exits 0, no conversation is `unconverted`, and the proof of [Old cards and shares](#old-cards-and-shares) | None needed: old links keep working at each point |
| 19 | One edit. API: `DFO_EMIT_V2_PATHS` `"true"`. Website, on: the other six switches, and `conversation_erase_enabled` `true`. Then the count of [erased conversations](#step-19-count-the-deleted-conversations), `admin migrate-pins`, `admin write-names` and the [owners of old shares](#owners-of-old-shares), for what the website stored since step 17 | A question on the site logs `POST /v2/search/resolve`. A download, a share and the graph explorer work. The commands end as in step 12 | An edit of the website back to kept |
| 20 | On dev the same day. In production the next morning, once the Jobs of 03:00 to 08:30 UTC have passed. Deploy the v2 docs corpus and set the same `v1_route_notices` for all six groups in `infra/<env>/website/env.auto.tfvars` and `infra/<env>/apis/env.auto.tfvars`. In production only, once: publish the libraries and the notice | A call to `/api/v1` carries `Deprecation` and `Sunset`, and `GET /v2` lists the same dates under `deprecations`. The published library answers a question | Notices: an edit. A published library version stays published |

The website's part of steps 15 and 19, written out:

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

### Backups and images

Take an on-demand backup of the environment's database server before steps 8, 11 and 17, and keep all three until step 27. One server holds every service's data, so they serve to recover single tables on a clone. A full restore loses all later work.

The registry deletes images older than 30 days beyond the ten newest. Before each release of steps 8, 9, 14, 17 and 26, record the digest that serves and tag it `way-back-<service>-<step>`, which the registry keeps:

```sh
gcloud artifacts docker tags add "$IMAGE@$DIGEST" "$IMAGE:way-back-<service>-<step>"
```

Remove the tags after step 27.

### Step 8: release the API

1. Before the release merges to `main`, with dev on its commit, check that production's assistant works with it: `deploy/release_pair_check.py --expect-apis <commit>` (`ai` `deploy/README.md`, "Release pairing check").
1. In production, save the database flags, then set `log_min_messages=fatal` and `log_min_error_statement=panic`, so that the server's log quotes no row (`apis` `deploy/README.md`, "Database errors in the logs"). Put the saved flags back after the last conversion of step 18. Apply no change to the `platform` stack between.
1. Before production's release, [#89](https://github.com/DevelopmentFinanceObservatory/analytics/pull/89) is on `main` of `analytics` and its dbt Job runs that image. The first build writes the delivery log line under another name, and the usage reports on `main` read the old one alone, so they would miss every delivery that reaches the API. If this comes late, run the dbt Job once with a `log_lookback_days` that reaches back to the release.
1. Pause the maintenance schedules by hand before the first deploy that applies migrations 1016 and 1017, and resume them after.
1. Deploy. A run that fails before traffic moves returns each Job with its image and args. Only if the run lost its runner, set the graph release Job back by hand, its image and `--args=-m,graph_release.job` (`apis` `deploy/README.md`, "Roll back").
1. In production, copy the question parser's image, which step 10 brings up (`infra/dfo-prod/apis/README.md`, "Search query parser").
1. Wait for a new origin catalogue before step 11. The scheduled Job moves to the new image after traffic does, and its next run builds one, in up to two hours. Do not start it by hand. It has passed when `format-8/current.json` in the catalogue bucket names a build made after the release, whose `source_documentation.json` has `citations` and `documents.dataTransformationDescription`, neither empty, for `dataset/InternationalAidTransparencyInitiative`. A dataset built on an older catalogue lacks its attribution and processing steps for good, since stored files are not written again. Wait again after a rollback and a second release.

This build also counts version 1's calls per minute for each account.

### Text of shares taken down

From step 8 a takedown of a version 1 share erases its title and payload in the API's store, for good. Shares taken down earlier keep theirs until a command erases them. Run it on a day after step 20 and before step 24, since nothing in the switch waits for it:

1. `admin erase-taken-down-shares` counts them.
1. With the owner's yes on that count, run it again with `--apply`. This cannot be undone.
1. Run it a last time without `--apply`. It counts 0.

These copies stay, and the count leaves them out:

- The website's own `share` table, which step 5 copied into the API. Nothing removes a row from it when its share is taken down. [Step 26](#step-26-the-websites-old-share-table) erases them all.
- The words on the cards that the share showed. `admin withdraw --erase-text` erases those of one chart.
- The `/v2` pages of a share whose owner is known, until the account is deleted.
- Backups: those of steps 8, 11 and 17 until step 27, and the server's automated backups and recovery logs until they expire. After a restore, erase again.

### Step 9: service tokens

Step 11 lets the API decide by service account, so a client without its token would then lose refreshes, saved versions, first-party charts and the weekly check of stored charts.

| Client | Build it needs | How to see it |
| --- | --- | --- |
| Assistant | Takes `authored`, which this website sends when a reader signs in and goes on with a conversation, and sends the token. In production, release the commit that "Environments and time" names, after step 8 and before the website | `authored: Authored` in `services/harness/src/harness/wire/requests.py`, `service_token_headers` in `packages/common/src/common/apis/client.py` |
| Replay probe | Sends the token | `IdTokenAuth` in `analytics`, `src/dfo_analytics/replay/apis.py` |
| Delivery counts | Read the delivery line under its old and its new name ([#89](https://github.com/DevelopmentFinanceObservatory/analytics/pull/89)), before step 8 | The next day `stg_delivery` has rows with `delivered_at` after the release. The reports' total alone proves nothing, since it counts answers from the edge cache too. |
| Weekly counts | Count the address that searches move to at this step ([#96](https://github.com/DevelopmentFinanceObservatory/analytics/pull/96), the commits of #93 for `main`) | The next day the dbt Job runs an image with #96, and `stg_website_requests` has POST rows with the route `/api/legacy-search/search/resolve`. The weekly count comes too late to prove this step, and its first whole week proves step 19 |

Take [#89](https://github.com/DevelopmentFinanceObservatory/analytics/pull/89), [#96](https://github.com/DevelopmentFinanceObservatory/analytics/pull/96) and the token's change into `main` of `analytics` by themselves. The probe on its `v2` branch reads `/v2`, which production does not serve yet. Release the rest of that branch on the day of step 20, then run the dbt Job once with a `log_lookback_days` that reaches back to step 17. Until then the reports miss datasets that assistants read through `/v2`, and two tests of the dbt Job warn because they do not know these reads:

- `assert_reconcile_dfo_apis`, from step 15 or the plan's first reads of `/v2`: more `lines` than `entries` on the doors `definition`, `snapshot`, `file_selector` and `observations`.
- `assert_reconcile_mcp`, from step 17: more `calls` than `lines`.

Their alert covers five tests and stays open meanwhile, so it reports no new fault. Each day look in the Job's `WARN` lines for a third test, which is a fault. Those lines give no rows, so run the queries of these two in BigQuery as well: any row other than the ones above is a fault.

### Step 10: check version 1 with v2 off

Production stays in this state for a night, and dev's tests run after step 20, so none of them shows it. On dev before step 11, and in production after step 10 with thirty of the questions:

- The 509 test questions on `/api` give the figures that they gave before step 8, or a difference with a written reason.
- Ten Studio questions, a card, a share, a download and a Library page work.

### Step 12: bring the data across

`apis` `deploy/README.md` holds the commands, under "Identity map", "Pinned versions" and "The identity version 2 setting". Beforehand, collect the three parts of the snapshot, assemble it and run the rehearsal. On a copy of production the last run gave the counts in the third column.

| Order | Command | Expected | On the copy |
| --- | --- | --- | --- |
| 1 | `datasets-maintenance backfill-frame1` | Exit 0 | 2 tables |
| 2 | `admin load-id-map` | Exit 1 is expected. `conflicting` 0, and `source_missing` only for ids with no stored version | 7,632 mapped, 4,963 `source_missing` |
| 3 | `admin prove-ops --dry-run --out`, which lists the datasets to build under `parents`. Build each that has a `/v2` dataset | Each built. One that reads its source without group totals has no dataset yet, and `POST /v2/datasets` stores it only after step 13, so it waits for step 17 | |
| 4 | `admin prove-ops --map --out`, with a new object name for each run. Cloud Logging cuts a report printed without `--out` | Exit 1 while a bare `ops_` id is unproven. For `input_unbuilt` and `input_unreadable`, build and run it again, apart from the datasets that wait for step 17 | |
| 5 | `admin migrate-pins`, dry run first, with `--accept-shortfall` for `derived_frame`, `derived_rendering` and `dataset_unmapped` | Exit 0. No other outcome is left, apart from `objects_missing` and `rows_unproven` where the dry run of `admin backfill-cited-frames` gives the pair the action `backfilled`. With such a pin this command exits 1 here and in each later run, and the gate of step 17 passes it as `kept` | 146 pins |
| 6 | `reconcile-slot-holds` | Exit 0, `failed` 0 | |
| 7 | `admin repair-definition-rows --dry-run` | `rewritten` 0, `deleted` 0 | |
| 8 | [Owners of old shares](#owners-of-old-shares) | The proof in that section | |

Stop when an id under `source_missing` has a stored version, or for a fault as [What the owner approves](#what-the-owner-approves) defines it.

### Step 15: one caller key

The site and the API make a digest of each caller with one key. With two keys, an account has two daily limits of model spend, and deleting the account misses one of them. Check before the edit: once guests have made pages, a new key on the website leaves them unable to edit those pages or move them to an account, for good. Read no key value.

1. On each service, read the revision that serves all traffic. The API's `DFO_CALLER_HMAC_KEY` and the website's `CALLER_HMAC_KEY` mount the secret `<env>-caller-hmac-key`.
1. The version that the API's revision names is the newest version of that secret, and it is enabled.
1. The website mounts `latest`, so its serving revision was created after that version.

If a check fails, compare the service's latest revision with the serving one. If the latest is right, traffic is held on an older revision: finish the deploy or the rollback by the repository's `deploy/README.md`. If only the website's revision is too old, deploy the website again. If a mount is wrong, apply that stack. If the secret has a version that Terraform did not make, stop, and agree on the repair first. Leave that version enabled, because the website reads `latest`, and do not raise `caller_hmac_key_version`: all environments share that number, so each would get a new key. Repeat the checks after any repair.

### Step 17: release the assistant

`apis` `deploy/README.md`, "Cited frames", holds the commands. Tell Studio's users beforehand when it closes, and that assistants connected to `/mcp` lose it for the same time.

1. Bring across what was made since step 12, with Studio open. Collect a new snapshot, run the rehearsal on it, and run `load-id-map`, which exits 1 because the `ops_` ids proven before count as `conflicting`. Run `prove-ops --dry-run --out` on it, post each entry under `parents` to `POST /v2/datasets` as `{"id": ..., "definition": ...}`, since a definition posted without its id can be stored under another, and build each dataset. Then run `prove-ops --map --out` as in step 12. What stays `input_unbuilt` has a blocked dataset or a build that failed. Run the rehearsal again with `--ops-outcomes` over the report that `--out` wrote, since it refuses the report of another snapshot, and `load-id-map` again, with `conflicting` 0. Then run `migrate-pins` as in step 12: dry run first, with the same options.
1. First pass, with Studio open. It runs the v2 environment's assistant image, whose commit must have no difference from the release commit.
1. Close the assistant. Run `migrate-pins` again, for the pins made during the first pass, then the second pass and the gate, with the `--accept-shortfall` options of step 12. The gate takes no `--accept-blocked`. Without the first the gate can refuse a pin. Write down each `dataset_unmapped` line that names a dataset made after the snapshot, and load nothing while the assistant is closed, since the gate would then refuse the pair.
1. In production, approve the deploy. On dev a merge deploys at once, so merge only when the gate has passed.
1. Reopen once the new revision holds all traffic.

The release pull request deletes `.github/v2-hold`, whose check fails any other pull request that brings the build to `dev` or `main`.

### Step 18: convert what is stored

Run these at once, in order. Files of the versions that step 17 imported answer 503 until the first ends.

1. `admin write-names`.
1. `<env>-ai-price-key-rewrite`, a dry run and then `--apply` until it exits 0 (`ai` `deploy/README.md`, "Price decision key rewrite"). Read the line `price_key_rewrite_refusals` after each run: these conversations lose the readings of a dataset and still count as converted. No run lists one that a reader's opening converted, so count them all from `plan_rewrite_conversations`, by the target `v2_conversion_with_refusals`. Their earlier state stays stored until step 24, and one that is written to cannot be put back. When the dry run names many more than the copy did, find the cause before `--apply`. Without this Job a conversation that takes over 30 seconds to convert is refused when its reader opens it. 2,121 conversations took 15 minutes with `--at-once 10` against 12 API servers. Production's limit is `apis_max_instances`, 5 by default, so start with the Job's own 4 at once. Execute it with `--task-timeout=2h`, since the Job stops after 30 minutes: a stopped run prints no refusals, and a stopped dry run starts again from the first conversation. Choose a quiet hour, have one person watch the API's answer times, and lower the number if they rise.
1. A new export of the [owners of old shares](#owners-of-old-shares), then `admin map-components --drain`, dry run first.

The second command starts the seven days in which each conversation can be put back.

Within the week after step 20, load the ids written down in step 17 as at its start, then run `migrate-pins`, a new export with `admin backfill-cited-frames`, and `admin write-names`. A card that was never shared loses its data after 30 days. These commands read the assistant's files, so only then set `datasets_backfill_reads_ai_frames` to `false`.

### Step 19: count the deleted conversations

`conversation_erase_enabled` ([#407](https://github.com/DevelopmentFinanceObservatory/infra/pull/407)) is `true` from the edit of step 19. Start the Job once by hand: `dfo-prod-website-conversation-erase`, or on dev `dfo-dev-website-staging-conversation-erase`. Each day it counts the deleted Studio conversations that the assistant still stores, and erases none. It passes when the line `conversation_erase_summary` has `apply` `false` and `failed` 0. It fails against any assistant older than step 17's.

### Owners of old shares

A share stores no owner when it is made, and the website alone knows who made it. Until the API has the owner, a person cannot edit the page of an old share, and deleting their account does not erase its text. Do this at step 12, before step 15 lets people edit pages, and again at steps 18, 19 and 24 for the shares made since.

1. The website writes the owners to its prefix of the private Datasets working bucket, as an execution of the Library share check Job: `--args=dist/collect-identity-references.cjs,--share-owners,--out,gs://<bucket>/website-identity-references/<name>.json`.
1. `admin map-components --drain --owner-export gs://<bucket>/website-identity-references/<name>.json`. Read the dry run without the export first: a dry run stores no owner.
1. Delete the object. It links people to their shares.

Take the export just before the run, since a person can delete a share or an account in between. It passes when:

- `shares` on the run's `legacy_share_owners` line equals `shares` on the website's `share_owners_collected` line, and is not 0;
- `absent` counts only shares that were taken down;
- the same command, run again before the object is deleted, gives `named` 0 and `page_waits` 0. A page that waits is one whose share could not be mapped: read its `legacy_component_stays_on_v1` line.

A share already edited on `/v2` is left as it is. The command exits 1 while any card stays on version 1, as in the next section.

### Old cards and shares

`admin map-components` moves version 1's cards and shares to component pages (`apis` `deploy/README.md`, "Map old cards and shares to components"). It exits 1 while any stays, and some stay for good, so read its lines. On the copy of step 2 run the dry run after `load-id-map`, `prove-ops --map`, `migrate-pins` and `backfill-cited-frames`. At steps 18 and 24 do a dry run, then the real run. It queues the builds that some live shares wait for (`legacy_calculation_builds`). When the worker has finished them, do the real run again. A run queues four builds at most, so repeat until each `calculation_unbuilt` that is left has a blocked dataset or a build that failed. On the copy do the same, with its own worker. It passes when:

- the last `legacy_component_mapping` line has `ids_left` false;
- `legacy_component_mapping_counts` has no deferred id under `failed`, `version_withdrawn`, `labels_unread`, `frame_unread`, `keep_unfinished`, `changed_during_map`, `version_unavailable` or `calculation_unbuilt`. At step 18 write down an id under `version_withdrawn`, or under `calculation_unbuilt` when its dataset is blocked or its build failed, and go on, since a failed build is tried again after an hour at the earliest. At step 24 one that is still there stays only if the owner accepts it by name;
- at step 24, the owner has accepted every `legacy_component_stays_on_v1` line with `mode` `live`. These charts stop updating when version 1 goes, and the backfill keeps their last figures. On the last copy of production they were 31 of 62 live shares. At step 18 they are only written down;
- at step 24, the owner has accepted the total of the others (`card` and `snapshot`), which keep opening with their stored figures.

The UN's server must be reachable. A copy of production cannot reach it, so count its cards apart there.

## Test dev

Run these in order on dev after step 20. They pass on a commit of each service. Write each result beside it in the release pull request of production's step 11. Studio's sign-in has a check against robots and a code by e-mail, so a person runs lines 4 to 7, 11 and 15, with three test accounts on separate inboxes. Studio takes 75 prompts a day for each inbox, so keep a fourth for a second run.

| # | Test | Pass mark | Time |
| --- | --- | --- | --- |
| 1 | State: the commit that serves on each service, the three settings maps, the [caller key](#step-15-one-caller-key), and a plan of every root | The release commits, all maps on, and one key. Every plan is empty but that of `dcp`, which has only the two changes that `infra/dfo-dev/dcp/dfo.README.md` names | 20 min |
| 2 | The 509 test questions on `/v2`, with a key | Each is answered, and every figure is the one that the v2 environment gives, since both read one graph server | 30 min |
| 3 | The site signed out: a question, its chart, each download format, the citation, the graph explorer, a guest page, a share opened in another browser | Each works. The downloaded figures are those on the page | 30 min |
| 4 | Sign in with the guest pages of line 3 open. Then edit, share, withdraw and restore a page, and read its history | The pages move to the account. The second account can change none of them | 20 min |
| 5 | Studio: ten of the 55 questions of step 1, with three known figures and one part that fails among them. Then a calculation, a change of unit, a saved canvas, and a live share | The figures are right, the failed part says so, and each card and share opens after a reload | 60 min |
| 6 | What version 1 made: an old conversation opened and continued, every live share, twenty cards, a snapshot, a Library page, a link to a version, a saved file address, and a call to `/api/v1` | Each opens with the figures it had before step 8. The call carries `Deprecation` and `Sunset`. Save these addresses and figures before step 8 | 30 min |
| 7 | What the night did: a Studio tab and a guest page left open since day 1 | Both go on without a new sign-in or a lost card | 10 min |
| 8 | Live figures: `admin mark-stale` with the present time as `--before`, a selection of the datasets behind a live share and a live calculation, and `--apply <count>` (`apis` `deploy/README.md`, "Rebuild after a build fix"). Then ask for each dataset with `POST /v2/datasets/{id}/versions`, run `reconcile-slot-holds`, and open both pages | The command gives `marked` above 0. The datasets that the two pages read have a build that began after the mark. Others may wait for a reader, since the daily pass builds four at a time and leaves out what was built in the last 24 hours. Neither page says `ended` | 30 min |
| 9 | Direct calls: a question, a build and a file with a key and without one, an unknown parameter, and more questions in a minute than the limit | The first six answer. The unknown parameter answers 400. The limit answers 429 with `Retry-After`, and a minute later the caller is served | 15 min |
| 10 | The Python and TypeScript releases against the site (`sdk`, the live journeys of `e2e.yml`), and an outside assistant connected to `/mcp` that asks, charts and downloads | Every journey passes. The assistant's tools have their v2 names | 30 min |
| 11 | Delete a third account, made for this line, with a page, a live share and a Studio conversation | All three stop opening. Those of the other two accounts still open | 15 min |
| 12 | A takedown of one version, with a chart made for this line, from the guide alone. Then the lift with `--reissue` for its `/v2` and `/api` ids, and a new build (`apis` `deploy/takedown.md`) | The figure is gone from `/api`, `/v2` and the site. After the build the version opens again under its old id. Its chart stays withdrawn | 45 min |
| 13 | Every Job with a schedule, started by hand: `sweep`, `age-operations`, `render-ahead`, `reconcile-slot-holds`, `recover`, the Library share check and the conversation erasure count | Each execution succeeds, and no live share or page of lines 4 to 6 stops opening | 30 min |
| 14 | 120 new questions a minute for ten minutes at the API's `/api/search/resolve`, which runs the same engine without a limit for each caller. At the same time, a key asks `/v2` 30 a minute. Servers as production will run them | No refusal and no restart. Memory and answer times are within the values of step 1 | 15 min |
| 15 | New guests, each in a fresh browser profile, until one is refused. Run it last: the address can register no guest again before midnight UTC | The first after `guest_issue_daily_max` is refused, with a message that says why | 10 min |

The [product tests](product-tests.md) are part of this gate. They follow what people do in every product, in a browser beside production at desktop and phone width, where the lines above prove the services. Production's step 8 waits until each of them has passed on dev. Lines 3 to 7, 10, 11 and 13 share steps with them, so do those once and write the result in both. Run line 15 after them.

A line that fails, here or there, keeps production from starting. Mend the fault in `v2` first, test it on the v2 environment, then release it to dev. Run again the line that failed, lines 1, 2, 5 and 6, and each line that uses the changed part. Production takes the mended commit by service, whether it has started or not. A release that was prepared with the older commit is not used:

- API, before step 11: production's step 8 releases the mended commit that dev serves, after a pairing check on dev, and waits for the catalogue, again if step 8 was done. Step 14 then takes another commit that changes `uv.lock` and no source file, which dev serves first. A commit of documents or tests alone is not deployed (`.github/scripts/deploy_decide.sh` in `apis`). After step 11: finish step 14, then release the mend as step 14 does, with the seven `ok` lines, `write-names`, and the wait for the catalogue.
- Website: release it as step 9, or again before step 15.
- Assistant: it goes out with step 17. Production keeps the assistant of step 9 until then. The v2 environment must run the mended commit first, because step 17 uses its image.

Step 15 waits until the API and the website run the same commits in both environments.

### What a week on dev would show

A day on dev is too short to show these. Each is looked for earlier, and watched in production:

| What | Before day 1, on the v2 environment | In production |
| --- | --- | --- |
| Memory that grows | It grows with each change to a new data release, so make ten changes between two releases under load. Then 24 hours at five questions a minute, sent as in line 14, without a deployment. The models cost about $3. The peak of the last change is at most 5% above that of the third (`peak_rss_bytes` of `graph_release_swapped`), and no server restarts | The alert "Apis service or datasets worker memory above 80%". Read the peak each day for two weeks |
| Daily Jobs, such as an expiry that removes too much | Run each of line 13 that exists there on three days in a row, and compare the live shares and kept versions before and after | Read the first scheduled runs, 03:00 to 08:30 UTC, on the morning after steps 13 and 20 |
| Datasets built again after 24 hours or 7 days | `admin mark-stale` on one dataset of each source, then on calculations over them. Figures move only where the source did | Open the live shares of line 6 each day for eight days |
| A new data release, or a new week's catalogue | One release published under load, with live shares open | The first of each after step 20: run line 2's three known figures and open the live shares |
| The Monday Jobs: the weekly counts and the replay probe | They run in production alone, so nothing here | Start each by hand after step 20, then read the first Monday |
| Limits that count a day, and sessions that last days | The limits' tests in `apis` with the clock moved. A session and a guest page opened three days before | 429 answers by caller each day, and failed sign-ins |
| What people do that no test does | The 55 Studio questions, and a day of use by people who did not build v2 | Hourly reading for two days, and the way back ready for seven |

Versions that nothing keeps expire 30 days after they are made. A week would not show that either. On the 31st day after step 11 and before step 24, read the line `datasets_v2_retention` of `age-operations`, and open the live shares and the pages of line 6. Delete no expired file before that has passed. `admin delete-expired-pinned` runs on `<env>-datasets-takedown`, since the account of `<env>-datasets-maintenance` may not delete a pinned file.

## Watch

Before step 8 write down who reads these, and who stands in. From step 15 until two days after step 20 read them every hour by day, and once before the night and once after the Jobs of 03:00 to 08:30 UTC. Then read them daily until version 1 goes.

For the first three hours after step 17, and again after step 19, open every ten minutes: three questions whose figures are known, a download, an old live share, and a question in Studio. In these hours two failures in a row count as the 30 minutes below.

 For seven days after step 18 the person who can go back is reachable, and no other change is released to `ai` or the website except a fix. Dev has no notification channel, so its alerts reach nobody: open them by hand.

| Signal | Where | Act when |
| --- | --- | --- |
| Failed questions | `resolve` log lines of `<env>-apis` with an `error_code`. A streamed failure answers 200 | Three in an hour, or one that fails again when asked again. At about 20 questions an hour a percentage says little |
| Other failed answers of `/v2` | The alert "/v2 failing outside search", and the request log | It opens |
| Answer times | The request log | A tenth of the answers take over twice the time measured in step 1 |
| Model spending near its limit | The alert "Model spend on /v2 near its limit" | Read which callers spend most |
| Model spending refused | The alert "Questions on /v2 refused for model spend" | It opens: visitors are refused until the next hour or the next day. One caller at its own part does not open it |
| Account deletion | 5xx of `POST /internal/components/delete-account`. The alert "/v2 failing outside search" counts it | Any that fails again when tried again |
| Studio charts refused | The alert "Charts refused on /v2", and any 4xx of `POST /v2/components` | Any run of 400 or 401 from the assistant: a token or a setting is missing |
| Callers over a limit | 429 answers of `/v2`, by caller | The website, the assistant or a known key holder is among them |
| Search failures | The alert "Search failing on the apis service" | It opens |
| Withdrawn data | The alerts `withholding_failed` and `withdrawn_datasets_stale` | Either opens |
| Maintenance | The alert "Datasets maintenance failed" | It opens, except for a run whose exit 1 this plan expects |
| Memory | The alert "Apis service or datasets worker memory above 80%", and `peak_rss_bytes` of each `graph_release_swapped` line | The alert opens, or the peak rises at three data releases in a row |
| Library shares | `<env>-website-library-share-check` (its name in dev has `-staging`) | It fails |
| Who still calls version 1 | `/api/v1` and `/api` calls by route in the analytics, with `/v2` counted beside them | Step 24 has the rule |

Go back (step 21) when a failure of questions, charts, downloads or account deletion lasts 30 minutes and its cause is not known. Between steps 17 and 19 the site's readers are on version 1, so going back is step 22 alone. Go back at once when a wrong figure is shown, unless version 1 shows the same one. Mend forward when the cause is known and a fix can be out within the hour.

## Go back

The way back moves the readers and leaves the API and its data where they are. Moving the site takes about 15 minutes once the edit of step 21 is planned. Step 22 closes Studio for at least 21 minutes, and for the restore besides. The rehearsal gives the time. Nothing stored on v2 is deleted.

| # | Step | Proof |
| --- | --- | --- |
| 21 | The prepared edit: website settings from on to kept. This alone takes v2 search, downloads and new pages off the site. Merge `main` into `dev` the same day, with a merge commit, and check that `git merge-base origin/main origin/dev` is the head of `main`. Otherwise, and after a squash or a rebase, the next release either turns v2 on again or finds nothing to change on the return. If the date can no longer hold, clear or move `sunset_at` in `v1_route_notices` of both roots in a later edit. In this one it would make the website wait for the API's apply, and stop if that fails | A question on the site logs `POST /api/search/resolve` on the API |
| 22 | If the assistant is at fault too: freeze `ai`'s released branch and disable its deploy workflow, close the assistant, restore its conversations, drop the triggers, serve the previous image by digest, reopen (`ai` `deploy/README.md`, "Rolling back from `/v2`"). Leave `harness_v2` on: the previous image ignores it, and a return needs it. Set `conversation_erase_enabled` to `false` | The job reports each conversation restored or already written to. A chart is made and opens |
| 23 | Keep the API's image and every setting. Freeze pushes to the website's released branch, since the next one deploys over this state | Component pages, `/v/` links and account deletion work |

The freeze of `ai` holds until the return has put the triggers back. Any push deploys the v2 assistant again, one that changes documents alone included, and conversations converted without the triggers cannot be restored.

For seven days after its conversion, a conversation that nobody has written to since can be put back in full. Any other opens as one started on v2 does: its text and charts are there, and the unit switch is not. Do not run `plan_rewrite --drop-backup` before step 24. "Going back from v2" in the website's `docs/development.md` lists what readers lose.

To return:

1. Set `datasets_backfill_reads_ai_frames` to `true` if it is off.
1. Collect a new snapshot, and load it as at the start of step 17, for what was made in between.
1. Take step 17 again. After the assistant is closed and the gate has passed, put the triggers back (`--create-triggers`), turn the deploy workflow on, and start it by hand, since the release is on the branch already.
1. Take steps 18 and 19.

## Remove version 1

At least 30 days after step 20. From step 26 there is no way back to version 1's readers without first restoring an API image that serves version 1.

| # | Step | Proof | Undo |
| --- | --- | --- | --- |
| 24 | Prepare ([Step 24](#step-24-before-version-1-goes)) | Every line of that section passes | |
| 25 | Let the API check API keys ([Step 25](#step-25-api-keys)). Turn the last switch on shortly before step 26, since a limit counts a keyed call twice while version 1 is served | A keyed question answers 200. The API's own `v2_request` line for it has `credential` `api_key` | An edit that turns the website's switch off, then the API's |
| 26 | Release the second build, one service at a time: website, assistant, API. Check the previous step's proof before each. The website must hold [#561](https://github.com/DevelopmentFinanceObservatory/website/pull/561) before the API is released, or it shows charts that have ended as live. Before the API, run `sweep-export-claims` once more on the old image and apply [#395](https://github.com/DevelopmentFinanceObservatory/infra/pull/395), which deletes its schedule: the second build has no such command. Once every proof here passes, erase [the website's old share table](#step-26-the-websites-old-share-table) | Every route of version 1 answers 410, and a dataset or a version read without a query answers 308 to its `/v2` address. The exceptions are the addresses of files: each one saved in step 24 gives the same data, and the same bytes where it names a digest or an export. They need the second build of the API. Between the website's release and the API's, and again during an undo, some answer 410 and some give the version's default file in place of the format asked for, so keep that time short. On the API's new image, `admin check-cited-files` exits 0, or lists only files that the owner has accepted. The library page of step 24 answers 403 to `DELETE /v2/components/{id}` with a wrong write token, and goes away with its own. Once every proof here has passed in production, publish sdk #144. The routes that [#1386](https://github.com/DevelopmentFinanceObservatory/apis/pull/1386) and [#559](https://github.com/DevelopmentFinanceObservatory/website/pull/559) list are among them. `/v2` works on the site, in Studio and in both libraries. Straight after the API's old revision takes no traffic, `admin backfill-cited-frames` and then the gate exit 0 on a new export, with no pair under `live_unpinned`: until then a read can move a live share to figures that nothing keeps | Undo the API first, then the assistant, then the website, each to its first-build release with its settings unchanged. Undo step 27 before any of them. Until the second build is back, `unshare` with an old write token works from release 0.11.0 and is refused from that of sdk #144 |
| 27 | Point the takedown Job at the API's image (`apis` `deploy/takedown.md`), then merge [#402](https://github.com/DevelopmentFinanceObservatory/infra/pull/402), which removes the v2 settings from every environment | `scripts/check-live-settings.sh` passes on every plan. It refuses while any running image still reads one | Revert the edit |
| 28 | Remove what is left of the old share table, once production has erased its rows and step 26 will not be undone ([Step 28](#step-28-what-is-left-of-the-old-share-table)) | No environment has the tables `share` and `share_ref`, or the Job `<env>-website-share-migrate` | None needed: both are empty or idle |

### Step 24: before version 1 goes

- First of all, while version 1 serves, make what step 26 tests. With Python release 0.11.0 and no account, share a page as a snapshot and keep its write token: a later release gives none. Save one file address of each kind and the file it gives: a dataset's, a saved chart's, the snapshot's `data_urls`, an export, and a calculation's that a saved chart uses, in a format that is stored. The commands below then carry them over with everything else. In the v2 environment, do this before it gets the second build, and take the proof of step 26 there first: the rehearsal's copy of production has no website.
- The first build is merged into the second, so that the second knows every route of version 1.
- Callers: each holder of a key that called version 1 in the last 30 days had a message at least 14 days ago. Calls without a key are counted by route, and the owner accepts the count.
- The prototypes site reads `/v2` ([#557](https://github.com/DevelopmentFinanceObservatory/website/pull/557)). It can move any day after step 15.
- The replay probe of `analytics` reads `/v2` and passes.
- `<env>-ai-price-key-rewrite` reads `unconverted` 0.
- The owner has seen the last `conversation_erase_summary`: `due` is the number of conversations to erase, and `unsaved` those of them whose owner still has an account. With the owner's yes, `conversation_erase_apply` is `true`. The first two daily runs then erase every conversation deleted so far, for good, and going back does not restore them. The backups of steps 8, 11 and 17 hold their text until step 27.
- `datasets_backfill_reads_ai_frames` is `true` again. Set it to `false` after step 26's last proof.
- New ids since step 12: load them as at the start of [step 17](#step-17-release-the-assistant). Then `backfill-frame1` and the same command with `--verify`, which reads `versions`, `unconvertible` and `hashless` 0 ("Replace the build that serves v1 and v2" in the second build's `apis` `deploy/README.md`). Then `migrate-pins` and `write-names` a last time, as in step 12. The second build has no `backfill-frame1`, and a version pinned in between and not moved loses its old address.
- Every live share that stays on version 1 has been opened. `map-components` lists them by digest, and `apis` `deploy/README.md`, "Find a holder from its digest", gives the id. Opening one stores its figures again, so that the next line can keep them.
- From a new export, `admin backfill-cited-frames` and then `admin cited-frames-gate` exit 0, with the `--accept-shortfall` options of step 12 and no pair under `live_unpinned`. Such a pair is what a live share shows and only a bucket that deletes after 30 days holds. Run `admin write-names` after the backfill, or the files of the versions it stored answer 503. Step 26 repeats all three.
- After that, since the backfill lets more shares move: [owners of old shares](#owners-of-old-shares) and then [old cards and shares](#old-cards-and-shares) pass, in the order given there.
- No `v2_version` row lacks `rows_sha256`, and each `version_withdrawn` line in the logs is explained.
- The owner has seen the result of `admin check-cited-files` on the rehearsal's copy of production (`apis` `deploy/README.md`, "Check the files that version 1 links name"): each `cited_file_not_served` line, and `computed`, the number of pinned results of calculations, whose links answer 410 in a format nobody stored. Results that nobody pinned are not counted, and their links stop when their file expires. The command is in the second build alone, so production runs it in step 26. The release removes no file: one that is missing then was missing before.
- Every item passes of "What each environment needs before this build runs", in the second build's `apis` `deploy/README.md`. [#400](https://github.com/DevelopmentFinanceObservatory/infra/pull/400) sets the accounts it asks for. It was written for an API that decides by secret, so bring it up to date with step 11 first: production stays at `account`.

### Step 25: API keys

[#548](https://github.com/DevelopmentFinanceObservatory/website/pull/548) holds the route that tells the API whose a key is, [#549](https://github.com/DevelopmentFinanceObservatory/website/pull/549) the switch that sends a key on, and [#393](https://github.com/DevelopmentFinanceObservatory/infra/pull/393) their settings.

1. Release the three with every setting off. #393 must first add both website settings, off, to the `variables` block of `infra/dfo-prod/website/tests/step6/rollout.tftest.hcl`, or production's edit fails that test.
1. Apply `api_keys` in the `apis` root.
1. Apply `api_key_introspection_accounts` in the `website` root.
1. Turn on `api_keys_upstream_enabled` in the `website` root. Sent to an API without `api_keys`, every keyed call answers 401.

The second build of the website ([#558](https://github.com/DevelopmentFinanceObservatory/website/pull/558)) always sends the key on and has no switch, so from step 26 the undo is the website's first build. In production mode it does not start while API keys are on and the two introspection settings are missing. The v2 environment needs them, or `API_KEYS_ENABLED` `false`, before #558 merges into `v2`.

### Step 26: the website's old share table

No page reads the table, and no deployment erases it. The commands are in `website` `docs/share-export.md`, "Erase the old table".

1. The website lists the ids and dates of its old shares.
1. `admin check-old-shares` compares the list with the API's shares. It passes with exit 0, `missing` 0 and `different` 0. A share taken down counts as copied. Any other result erases nothing and goes to the owner, since the API imports no share from step 11 on. Step 5 makes it unlikely: its last run found each row in the API or imported it, and no row is added to the table.
1. With the owner's yes on `shares`, the website erases the rows, for good. It takes the `checked` value of the line that passed, and keeps every row if the table has changed since. `old_shares_erased` counts the same `shares`.
1. Delete the list. An id opens its share.

### Step 28: what is left of the old share table

A deployment of the first build needs the Job, so neither change merges before.

1. Here: remove `infra/stacks/website/share_migrate_job.tf`, its links in both roots, and `SHARE_MIGRATE_JOB_WEBSITE` in `scripts/deploy-targets.sh`.
1. In `website`: a migration that drops the two tables and refuses while either has a row. Each deployment applies migrations by itself.

## Pull requests

Every pull request of the first build merges into `v2` in one batch with one deployment, since a merge into `v2` of `ai` or `website` redeploys the test environment. Three of them go in this order, or the conversion Job of step 18 fails: infra #404, apis #1387, ai #636. Three others merge and deploy together, since they rename an option of `/v2`: apis #1404, ai #643 and website #567. [Infra #409](https://github.com/DevelopmentFinanceObservatory/infra/pull/409), which gives the API the notice dates of step 20, can go before or after them.

| Repository | First build | Second build |
| --- | --- | --- |
| apis | [#1392](https://github.com/DevelopmentFinanceObservatory/apis/pull/1392), which joins [#1298](https://github.com/DevelopmentFinanceObservatory/apis/pull/1298), [#1343](https://github.com/DevelopmentFinanceObservatory/apis/pull/1343), [#1359](https://github.com/DevelopmentFinanceObservatory/apis/pull/1359), [#1367](https://github.com/DevelopmentFinanceObservatory/apis/pull/1367), [#1369](https://github.com/DevelopmentFinanceObservatory/apis/pull/1369), [#1375](https://github.com/DevelopmentFinanceObservatory/apis/pull/1375), [#1384](https://github.com/DevelopmentFinanceObservatory/apis/pull/1384), [#1385](https://github.com/DevelopmentFinanceObservatory/apis/pull/1385), [#1386](https://github.com/DevelopmentFinanceObservatory/apis/pull/1386). Then [#1382](https://github.com/DevelopmentFinanceObservatory/apis/pull/1382), [#1387](https://github.com/DevelopmentFinanceObservatory/apis/pull/1387), [#1388](https://github.com/DevelopmentFinanceObservatory/apis/pull/1388), [#1389](https://github.com/DevelopmentFinanceObservatory/apis/pull/1389), [#1390](https://github.com/DevelopmentFinanceObservatory/apis/pull/1390), [#1394](https://github.com/DevelopmentFinanceObservatory/apis/pull/1394), [#1395](https://github.com/DevelopmentFinanceObservatory/apis/pull/1395), [#1397](https://github.com/DevelopmentFinanceObservatory/apis/pull/1397), [#1404](https://github.com/DevelopmentFinanceObservatory/apis/pull/1404), [#1410](https://github.com/DevelopmentFinanceObservatory/apis/pull/1410) | [#1344](https://github.com/DevelopmentFinanceObservatory/apis/pull/1344) and what is stacked on it, [#1417](https://github.com/DevelopmentFinanceObservatory/apis/pull/1417) included |
| ai | [#635](https://github.com/DevelopmentFinanceObservatory/ai/pull/635), [#636](https://github.com/DevelopmentFinanceObservatory/ai/pull/636), [#640](https://github.com/DevelopmentFinanceObservatory/ai/pull/640), [#643](https://github.com/DevelopmentFinanceObservatory/ai/pull/643). Into `dev`, [#641](https://github.com/DevelopmentFinanceObservatory/ai/pull/641), before step 9 | [#595](https://github.com/DevelopmentFinanceObservatory/ai/pull/595) and its stack, up to [#634](https://github.com/DevelopmentFinanceObservatory/ai/pull/634) |
| website | [#559](https://github.com/DevelopmentFinanceObservatory/website/pull/559), [#561](https://github.com/DevelopmentFinanceObservatory/website/pull/561), [#563](https://github.com/DevelopmentFinanceObservatory/website/pull/563), [#565](https://github.com/DevelopmentFinanceObservatory/website/pull/565), [#567](https://github.com/DevelopmentFinanceObservatory/website/pull/567) | [#542](https://github.com/DevelopmentFinanceObservatory/website/pull/542), [#556](https://github.com/DevelopmentFinanceObservatory/website/pull/556), [#558](https://github.com/DevelopmentFinanceObservatory/website/pull/558), [#568](https://github.com/DevelopmentFinanceObservatory/website/pull/568), [#550](https://github.com/DevelopmentFinanceObservatory/website/pull/550), and [#492](https://github.com/DevelopmentFinanceObservatory/website/pull/492) or its successor with the client of the final contract. [#548](https://github.com/DevelopmentFinanceObservatory/website/pull/548), [#549](https://github.com/DevelopmentFinanceObservatory/website/pull/549) for step 25. [#557](https://github.com/DevelopmentFinanceObservatory/website/pull/557) into `prototypes`, after step 15 |
| docs | [#79](https://github.com/DevelopmentFinanceObservatory/docs/pull/79), [#80](https://github.com/DevelopmentFinanceObservatory/docs/pull/80), [#81](https://github.com/DevelopmentFinanceObservatory/docs/pull/81) | |
| analytics | [#93](https://github.com/DevelopmentFinanceObservatory/analytics/pull/93), [#94](https://github.com/DevelopmentFinanceObservatory/analytics/pull/94). Into `main`, [#89](https://github.com/DevelopmentFinanceObservatory/analytics/pull/89), [#95](https://github.com/DevelopmentFinanceObservatory/analytics/pull/95) and [#96](https://github.com/DevelopmentFinanceObservatory/analytics/pull/96), before step 8 | The replay probe on `/v2`, before step 24 |
| sdk | [#139](https://github.com/DevelopmentFinanceObservatory/sdk/pull/139) and [#143](https://github.com/DevelopmentFinanceObservatory/sdk/pull/143), generated again after the last change of the contract, published at step 20 | [#140](https://github.com/DevelopmentFinanceObservatory/sdk/pull/140). [#144](https://github.com/DevelopmentFinanceObservatory/sdk/pull/144), on #143, merged and published after production's API of step 26, since `unshare` with an old token needs it |
| infra | [#404](https://github.com/DevelopmentFinanceObservatory/infra/pull/404), and this plan and its checks, released at step 6. [#401](https://github.com/DevelopmentFinanceObservatory/infra/pull/401) stays a draft: its file is added by hand for the load test | [#393](https://github.com/DevelopmentFinanceObservatory/infra/pull/393) for step 25. For step 26, [#395](https://github.com/DevelopmentFinanceObservatory/infra/pull/395) and then [#400](https://github.com/DevelopmentFinanceObservatory/infra/pull/400). [#394](https://github.com/DevelopmentFinanceObservatory/infra/pull/394) after step 26, when no version 1 operation can run. [#402](https://github.com/DevelopmentFinanceObservatory/infra/pull/402) for step 27 |

The release pull requests from `v2` conflict with `main` in `apis`, `website` and this repository, so each is prepared and tested ahead of its step.

Close [#400](https://github.com/DevelopmentFinanceObservatory/infra/pull/400) and [#319](https://github.com/DevelopmentFinanceObservatory/infra/pull/319) without merging them. [#405](https://github.com/DevelopmentFinanceObservatory/infra/pull/405) replaces the first, and creates the same nightly evaluation account as the second, which targets `main`. The second also adds the setting `SEARCH_SKIP_CACHE_SERVICE_ACCOUNTS`, which only [apis #776](https://github.com/DevelopmentFinanceObservatory/apis/pull/776) reads, an open change into `dev`: it needs another way past the cache.

## Open decisions

Each belongs to the owner and holds the step beside it:

- The date of the switch, and with it the date in the notice (step 20).
- When `GET /v2` stops saying `stability: preview`. The 180 days' notice of a breaking change starts then (step 20).
- How many new guests an address may register in a day: `guest_issue_daily_max` is 50 in production, 5 by default in dev and 500 in the v2 environment (step 15).
- The size and number of the API's servers, a second one that is always on included, and the database's `max_connections`, whose change restarts the database (step 1).
- The warm instance of the question parser, about $39 a month (step 10).
- The daily ceiling of model spending on `/v2`. `model_spend_ceiling_usd` is $10, of which $4 is for people who are not signed in, at most $0.67 in an hour. One address can use half of that hour, about $0.33, whether its questions come straight to `/v2`, through the public MCP server, or both. Its day is $0.40 for the first and $2 for the second. Two heavy addresses together can still use up an hour, and then new questions are refused for everyone who is not signed in until the next hour. The alert "Model spend on /v2 near its limit" opens at 80% of a shared amount.
- Erasing the text of version 1 shares that were already taken down, for good (after step 20), and the website's old copy of every imported share (step 26).
- Erasing the assistant's copy of every deleted Studio conversation, for good (step 24).
- Old cards and shares that cannot move: whether they may stay, and which live ones may stop updating. Step 2 lists them, and step 24 asks.

## Known faults

Net or gross asked for in French, Spanish or German is not read. Version 1 has the same fault.
