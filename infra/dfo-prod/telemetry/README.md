# telemetry (prod)

Prod's telemetry plumbing in BigQuery, which the team dashboard reads through the `dfo_reporting` dataset. The stack has the Cloud Run log bucket, the datasets that usage data lands in, the accounts and scheduled Jobs of the analytics repository, and the access of the dashboard's readers. The `.tf` files and the `sql` directory are symlinks to `infra/stacks/telemetry`. This directory has prod's backend, tfvars and lock file. The stack exists in prod only.

Every dataset is in the EU multi-region, so one query can read them all. Every dataset-level grant is a `google_bigquery_dataset_access`, and no dataset declares `access` blocks except `logs_daily_archive` ("Logs"). Authoritative blocks, or `google_bigquery_dataset_iam_*` resources, would remove the other entries on the next apply, including authorised-view entries such as the one `billing_dfo.costs` needs on `billing_export`.

## Logs

The sink `dfo-prod-telemetry` copies the request, stdout and stderr logs of every Cloud Run service and Job into the bucket `dfo-prod-telemetry`, which keeps them for `log_retention_days` (365). The filter names resource types and log ids, so a new or renamed service needs no change here. It leaves out the website's usage-event lines (`jsonPayload.message="event"`): they repeat the Postgres `event` table, which the website export copies, and they contain the first 500 characters of each search query. The sink routes only entries written since it started, on 2026-10-23.

The linked dataset `dfo_logs` shows the entries as the view `dfo_logs._AllLogs`. They contain request IPs and user agents. These principals can read them:

- `dfo-prod-analytics-ci`, `dfo-prod-analytics-runner` and the analytics developers, through dataset grants ("Analytics repo").
- Any principal with a project-level BigQuery data role: the applier (`roles/bigquery.dataOwner`), `dfo-prod-dc-ing-pst-sa` (`roles/bigquery.dataEditor`) and the project owners.
- If the linked dataset has BigQuery's default `projectWriters` and `projectReaders` entries, the project's editors (the default compute service account and the Google APIs service agent) and viewers (`dfo-infra-planner`).

`logs_daily_archive` is the only record of the raw entries before the sink started. They contain caller IPs and user agents, so its one `access` block gives `OWNER` to the project owners alone. That block is authoritative: an apply removes any grant added outside it. It is not an analytics source.

## Alerts

Every alert in this stack notifies `one-data-platform-alerts`, a Cloud Monitoring channel that posts to the private Slack channel #one-data-platform-alerts. `alert_notification_channel` in `env.auto.tfvars` names it. It is made by hand in the console, as "Alerts" in `infra/dfo-prod/apis/README.md` describes, and plan fails until it exists.

An alert named `<Job> Job execution failed` fires on one failed execution. One named `<Job> Job not succeeding` fires when a Job has no succeeded execution in the window below. It catches what a failure alert cannot see: a paused or failing Scheduler trigger, a renamed or deleted Job, or every run failing. It reads stored data and also fires when the series is absent, so it opens within minutes of an apply that creates it and closes after the Job's next success. Without a success it stays open for seven days, since a shorter timer would close the incident while no execution succeeds.

| Job | Failed alert | Not succeeding for | Note |
| --- | --- | --- | --- |
| `dfo-prod-website-export` | yes | 3 hours | In the website stack |
| `dfo-prod-langfuse-export` | yes | 3 hours | In the ai stack. Langfuse Cloud keeps observations for a limited time, so a long run of failures loses data |
| `dfo-prod-analytics-dbt` | no | 9 hours | The next run retries: a build replaces the last three days |
| `dfo-prod-analytics-edge` | no | 3 hours | The next run retries: the extract reads each object for three days after it lands |
| `dfo-prod-analytics-freshness` | yes | 9 hours | A failure means that a source of the dbt build is older than the error threshold in the analytics repository's `dbt/models/sources.yml` |
| `dfo-prod-analytics-grade`, `-ga4-user-ranges` | yes | 26 hours | |
| `dfo-prod-analytics-topics-turns`, `-topics-specs` | yes | 26 hours | |
| `dfo-prod-analytics-topics-variables`, `-repos`, `-lighthouse`, `-replay` | yes | 192 hours | |
| `dfo-prod-analytics-citations` | yes | 840 hours | |
| `dfo-prod-analytics-call-specs` | no | 5 hours | The Job skips three runs a night, so two successes can be four hours apart |

The not-succeeding alert of a topics pass, a probe or `call-specs` exists only while its entry in `analytics_probes_enabled` is true. Those of the dbt and freshness Jobs need `analytics_dbt_schedule_enabled`. Cloud Monitoring evaluates a PromQL condition that looks back 8 to 16 days at most hourly, and one that looks back 32 to 93 days at most every 6 hours, so the alerts with a window of 192 and 840 hours use those intervals.

Four more alerts read log lines. The first three cover runs that succeed, so no Job alert sees them:

- `dfo-prod-analytics-edge lost rejected, unreadable or deleted objects`: the extract's `run summary:` line has `rejected=`, `unreadable=` or `deleted=` above zero. Each such object's deliveries are lost. A rejected object was named in `EDGE_REJECT_OBJECTS`, an unreadable one could not be decompressed or exceeded 256 MiB, and a deleted one left the bucket between the listing and the read.
- `dfo-prod-analytics-call-specs lost observation rows`: a line with `event="observation_spec_lost"`, for a row that failed its last attempt. `observation_id` and `last_status` name it.
- `dfo-prod-analytics-dbt reconciliation test warned`: a `WARN` line for `assert_reconcile_dfo_apis`, `assert_reconcile_mcp` or `assert_reconcile_studio`, which compare a producer's feeds per day, or for `assert_backfill_deliveries_counts_are_frozen` or `assert_delivery_line_cutover_vars_match_the_data`, which guard the delivery-line cutover. One incident stays open while the warning stands, and closes five hours after the last `WARN` line.
- `dfo-prod permanent dataset bytes over budget`, a warning: the API service or the `dfo-prod-datasets-maintenance` Job logs `permanent_bytes_over_budget`. The bytes include the cited versions and their inputs. It notifies at most once an hour.

## Search Console

`searchconsole` takes Search Console's bulk data export, turned on by hand ("After the first apply"). `search-console-data-export@system.gserviceaccount.com` has `WRITER` on it and `roles/bigquery.jobUser` on the project. If the bulk-export setup refuses the dataset-level grant, give that account project-level `roles/bigquery.dataEditor`, as Search Console's setup docs ask.

## Web history before the exports

Neither the GA4 BigQuery link nor Search Console's bulk export backfills, and developmentfinance.org has been live since 2026-10-05. Two loaders write the days before each export's first day to the dataset `web_history`:

- `scripts/load-ga4-history.sh` writes `ga4_pages_daily` and `ga4_daily`. The second has its own totals, since users do not sum across pages.
- `scripts/load-search-console-history.sh` writes `search_console_pages_daily` and `search_console_daily`.

`sum_position` is on the bulk export's scale, where the top position is 0, so history and export rows union without adjustment and `sum_position / impressions + 1` is the average position that Search Console shows. The Search Console loader strips the query string and fragment from each URL. The export's `url` keeps query strings, so a view must strip them before the union. GA4 days are in the property's reporting time zone and Search Console days in Pacific Time, as in their exports. The analytics models take history rows only for days before each export's first day.

The loaders run as `dfo-prod-web-history`, the `web_history_service_account` output. Before the first run, once:

- In GA4, under Admin, Property access management, add that account's address with the Viewer role. Add `dfo-prod-analytics-ga4-ranges`, the account of the `dfo-prod-analytics-ga4-user-ranges` Job, the same way.
- In Search Console, under Settings, Users and permissions, a property owner adds the address as a Restricted user.
- Give the person who runs the loaders `roles/iam.serviceAccountTokenCreator` on the service account. Terraform does not manage this binding, so it stays until `remove-iam-policy-binding` with the same flags removes it.

```sh
gcloud iam service-accounts add-iam-policy-binding \
  "$(terraform -chdir=infra/dfo-prod/telemetry output -raw web_history_service_account)" \
  --project=prod-fin-observatory --member=user:<address> --role=roles/iam.serviceAccountTokenCreator
```

Then, from the repository root, load from launch to the day before each export's first day. `<site_url>` is `sc-domain:developmentfinance.org` for a Domain property, or the URL prefix with its trailing slash.

```sh
scripts/load-ga4-history.sh <ga4_property_id> 2026-10-05 <day before the GA4 export's first day>
scripts/load-search-console-history.sh <site_url> 2026-10-05 <day before the bulk export's first day>
```

A run replaces every day in its range in one transaction, so a rerun is safe. Both APIs finish a day's figures about 2 to 3 days late, so a loader refuses an end date later than 4 days before today in UTC.

## Cloudflare page loads

Cloudflare counts every visitor's page loads, whatever their consent, and keeps 30 days of them. `web_history.cloudflare_daily` has them per UTC day for 2026-10-05 to 2026-10-23, the days before the website's request log gained the status and bot fields that `website_requests_daily` reads. No Cloudflare token is kept for this. The figures come from a query of the GraphQL Analytics API over the zone, run by hand within 30 days of the day it counts:

```graphql
httpRequestsAdaptiveGroups(limit: 1000, orderBy: [date_ASC], filter: {date_geq: $start, date_leq: $end, requestSource: "eyeball", edgeResponseContentTypeName: "html", clientRequestHTTPMethodName: "GET", edgeResponseStatus: 200, clientRequestHTTPHost_in: ["developmentfinance.org", "www.developmentfinance.org"]}) { dimensions { date verifiedBotCategory } count }
```

`page_loads` sums a day's groups with an empty `verifiedBotCategory`, and `verified_bot_page_loads` the rest. Write them as JSON lines, one per day with `date`, `page_loads` and `verified_bot_page_loads`, and from the repository root run:

```sh
scripts/load-cloudflare-history.sh <rows.jsonl> <start_date> <end_date>
```

The loader runs as the history loaders' service account and needs only `roles/iam.serviceAccountTokenCreator` on it. It replaces every day from start to end, so a day the file leaves out has no row afterwards. Cloudflare's figures are final once the UTC day ends, so the end date may be as late as yesterday in UTC.

### Page loads per path

The prototypes app at developmentfinance.org/prototypes is a Cloudflare Worker, so its page loads never reach the website's request log. `web_history.cloudflare_pages_daily` has them per UTC day and path for 2026-11-16 to 2026-11-17. The query is the one above with `clientRequestPath_like: "/prototypes%"` added to the filter and `clientRequestPath` to the dimensions. An answer with 1,000 groups may have been cut short, so split its range. Write one JSON line per day and path, with `path` beside the three fields above, and run:

```sh
scripts/load-cloudflare-pages-history.sh <rows.jsonl> <start_date> <end_date>
```

It replaces days and refuses end dates as the daily loader does.

## Website page views before the request log

`web_history.website_page_history` has the website's page views per UTC day for 2026-10-14 to 2026-10-23, rebuilt from Cloud Run's request log with the website's bot test, isbot 5.2.2. 2026-10-14 counts from 06:21 UTC, when the public domain first reached the service. Cloud Run's log bucket keeps 30 days, so those days cannot be captured again. `website_page_views_daily` takes history rows only for days before the request log's first parsed day, so overlapping days are safe to load and serve as a check.

```sh
scripts/capture-website-page-history.sh <start_date> <end_date> > page-views.jsonl
scripts/load-website-page-history.sh page-views.jsonl <start_date> <end_date>
```

The capture changes nothing in Google Cloud and writes no URL or user agent to disk. It needs `roles/logging.viewer` on the project, jq, and node with npm, and refuses a start date older than today minus 29 days. The loader needs the same role as the Cloudflare loaders.

The rebuild counts a few requests differently from the website's log. It leaves out every host but `developmentfinance.org` and `www`, counts a document prefetch as a page, finds RSC requests by the `_rsc` query parameter in place of the `rsc: 1` header, and dates a request by its arrival in place of the end of its response.

## GA4 unique users

GA4's active users do not sum across days, since a visitor who returns counts on every day they visit. Two sources give unique users over a period. Both count only visitors who accepted analytics storage, as every GA4 user figure does.

- `ga4_daily`'s `users_sketch` is an HLL++ sketch of each export day's active users, so `HLL_COUNT.MERGE` gives the unique users of any window of export days, within HLL++ error. It starts on the GA4 export's first day, 2026-10-23, and is NULL on the history days before it.
- `ga4_user_ranges` has the Data API's active, total and new users over fixed ranges, for every day GA4 has data (from 2026-10-14). Each range ends at the data end, the earlier of yesterday and GA4's last day with data. The ranges are: since 2026-10-05; the last 7 and the last 28 days; and each ISO week and calendar month from the ones that contain 2026-10-05. A range that ends before GA4's first day with data has no row.

The Job `dfo-prod-analytics-ga4-user-ranges` replaces `web_history.ga4_user_ranges` daily. GA4 revises a day for 2 to 3 days, and each run rereads every range. To run it by hand:

```sh
gcloud run jobs execute dfo-prod-analytics-ga4-user-ranges --region europe-west1 --project prod-fin-observatory --wait
```

## Reporting tables

The scheduled dbt build writes the tables in `dfo_reporting` as `dfo-prod-analytics-runner`, the dataset's one writer, and the analytics repository documents each table. The tables contain counts, sums, durations, sketches and route or page paths, and no user id, IP, raw conversation id or free text.

## Edge request logs

`dfo-prod-edge-logs-prod-fin-observatory` takes the dataset-read request lines that the edge-logs stack's Cloudflare Logpush job writes. The lines contain raw client IPs, so batches (`*.log.gz`) are deleted three days after they are written, which leaves time to repair a fault in the load into BigQuery, and soft delete is off. Cloudflare's `logpush@cloudflare-data.iam.gserviceaccount.com` has `roles/storage.objectAdmin` on the bucket. Copy the `edge_logs_bucket` output into the edge-logs stack's `edge_logpush_bucket`. [`infra/dfo-prod/edge-logs/README.md`](../edge-logs/README.md) has the fields, the cost, and the order to turn the job and the cache on.

## Analytics repo

The private repository `DevelopmentFinanceObservatory/analytics` has a dbt project that turns the raw usage data into usage metrics, and every metric's logic. This stack has only the datasets it writes and the accounts that run it. The project reads fifteen source datasets: `dfo_logs`, `website_export`, `langfuse_export`, the GA4 export (`analytics_556773461`), `searchconsole`, `billing_dfo`, `web_history`, `edge_export`, `studio_grades`, `repo_search`, `lighthouse`, `replay_probe`, `citation_probe`, `topics` and `langfuse_specs`.

The billing account also bills projects outside DFO, so the project reads billing through `billing_dfo.costs`, a view that keeps only the projects in `spend_callers` (`reporting.auto.tfvars`), labelled with their caller. No account or developer here reads `billing_export` itself. `tests/billing_dfo_costs.test.sh` runs the view over literal rows.

Each dbt target writes one EU dataset:

| Dataset         | Written by                                              | Table expiration |
| --------------- | ------------------------------------------------------- | ---------------- |
| `analytics`     | `dfo-prod-analytics-runner`, the `prod` target          | none             |
| `analytics_ci`  | `dfo-prod-analytics-ci`, the `ci` target                | 1 day            |
| `analytics_dev` | analytics developers' own credentials, the `dev` target | 7 days           |

A model the analytics repository places in any other dataset with `+schema` fails at build until `analytics.tf` grants the runner `WRITER` on that dataset.

The principals secret's `analytics_developers` object lists the people who build models against prod data. Each gets `roles/bigquery.jobUser` on the project, `READER` on the fifteen sources (the request IPs and user agents in `dfo_logs` included), and `WRITER` on `analytics_dev`. Someone who only reads the dashboard belongs in `readers` instead. Developers share `analytics_dev`, so the last build of a model replaces anyone else's. The variable `DBT_BIGQUERY_DEV_DATASET` points a developer's build at another dataset, which needs its own grant.

CI signs in through Workload Identity Federation, so no account has a key:

- `dfo-prod-analytics-ci` runs the `dbt-build` job. It admits only runs on `refs/heads/main`, since the account reads `dfo_logs` and a pull request must not mint a token for it.
- `dfo-prod-analytics-deployer` runs the `Deploy` workflow, which pushes the job image to the Docker repository `analytics` in Artifact Registry and moves the Jobs to it. It admits only a job on `refs/heads/main` that declares the `production` GitHub Environment, so a pull request cannot push an image. The registry keeps the ten newest images and deletes older tagged ones after 30 days.

The pool admits only the repositories in `foundation`'s `github_repositories`, so the repository's numeric id sits in both stacks: the `analytics` entry in `infra/dfo-prod/foundation/env.auto.tfvars` and `analytics_repository_id` in this directory's `env.auto.tfvars`. While `analytics_repository_id` is null, neither binding exists. After the apply, set the repository variables:

```sh
gh variable set GCP_WIF_PROVIDER --repo DevelopmentFinanceObservatory/analytics \
  --body "$(terraform -chdir=infra/dfo-prod/foundation output -raw workload_identity_provider)"
gh variable set GCP_CI_SERVICE_ACCOUNT --repo DevelopmentFinanceObservatory/analytics \
  --body dfo-prod-analytics-ci@prod-fin-observatory.iam.gserviceaccount.com
```

The `dbt-build` job is skipped until they exist. Give the repository a `production` Environment whose deployment branch policy admits main alone, and set `GCP_DEPLOY_SERVICE_ACCOUNT` to the `analytics_deployer_service_account_email` output.

## Analytics jobs

Thirteen Cloud Run Jobs in `europe-west1` run the analytics repository's image. `analytics_jobs.tf` has each Job's command, settings, memory and timeout. Each Job and account name below follows `dfo-prod-analytics-`.

| Job | Account | Schedule (UTC) | Writes | Secrets |
| --- | --- | --- | --- | --- |
| `dbt` | `runner` | every 4 hours at minute 25 | `analytics`, `dfo_reporting` | none |
| `edge` | `edge` | hourly at minute 5 | `edge_export` | `dfo-prod-caller-hmac-key` |
| `grade` | `grader` | daily at 04:30 | `studio_grades` | Langfuse pair, grader key |
| `freshness` | `runner` | every 4 hours at minute 50 | nothing | none |
| `repos` | `repos` | Mondays at 04:00 | `repo_search` | `dfo-prod-analytics-repos-github-token` |
| `lighthouse` | `lighthouse` | Mondays at 05:00 | `lighthouse` | `dfo-prod-analytics-lighthouse-psi-api-key` |
| `replay` | `replay` | Mondays at 06:00 | `replay_probe` | `dfo-prod-verify-principal`, `dfo-prod-website-export-hmac-key` |
| `citations` | `citations` | 1st of the month at 06:00 | `citation_probe` | `dfo-prod-analytics-citations-openai-api-key`, `dfo-prod-analytics-citations-gemini-api-key` |
| `topics-variables` | `topic-vars` | Mondays at 07:00 | `topics` | TypeSafe key |
| `topics-turns` | `topic-turns` | daily at 05:45 | `topics` | TypeSafe key, Langfuse pair |
| `topics-specs` | `topic-specs` | daily at 08:00 | `topics` | `dfo-prod-records-principal` |
| `call-specs` | `call-specs` | hourly at minute 35, except 04:35 to 06:35 | `langfuse_specs` | Langfuse pair |
| `ga4-user-ranges` | `ga4-ranges` | daily at 06:00 | `web_history` | none |

The Langfuse pair is `dfo-prod-langfuse-public-key` and `dfo-prod-langfuse-secret-key`, which the ai service exports with. The TypeSafe key is `dfo-prod-analytics-grader-typesafe-api-key`. `analytics_grade_decision_backend` selects the grader's key: the TypeSafe key for `jev`, the default, or `dfo-prod-analytics-grader-gemini-api-key` for `gemini`. The topics passes read the TypeSafe key too, so it needs a live version whatever backend is selected. A Job reads each secret's latest version when an execution starts, and its account can read no other secret.

`edge` mounts the caller key that the website and dfo-apis use, so one client has one caller id in all three. `replay` mounts the website export's key, so a `share_digest` in `replay_probe` equals the export's digest of the same `shareId`. `dfo-prod-verify-principal` opens dfo-apis' analysis verify route and Presentation share sample alone ("Verify principal" in `infra/dfo-dev/apis/README.md`). The `replay` and `topic-specs` accounts have `roles/run.invoker` on `dfo-prod-apis`.

`topic-specs` is the only job account that reads the `analytics` dataset. Its `stg_log_lines` table has user agents and hashed IP caller ids (`ip:<hash>`). `grader`, `topic-turns` and `call-specs` read `langfuse_export`, and `topic-turns` also reads `website_export`, for the example questions.

Why the Jobs run as they do:

- No Job retries a failed task, so the next scheduled run is the retry, and each timeout ends an execution before the next trigger.
- `edge` at minute 5 loads the hour that the build at minute 25 reads, and `freshness` at minute 50 reads the sources after both.
- The grader's lease (`GRADE_RUN_TIMEOUT_MINUTES`) and its task timeout are one number, so each run finds the last run's lease ended or lapsed.
- The users of the TypeSafe key do not overlap: `grade` at 04:30 and `topics-turns` at 05:45, each with a 60-minute timeout, then `topics-variables` at 07:00.
- The users of the Langfuse key do not overlap: the ai stack's export at minute 0 (30-minute timeout), then `call-specs` at minute 35 (20-minute timeout), which skips the hours of `grade` and `topics-turns`.
- `topics-specs` makes one call at a time, since a members call can take one of the two materialise permits of an apis instance, which answers 503 while both are in use.
- A topics pass stops starting work 50 minutes in and exits 0. A run labels at most 50,000 items, and `topics-variables` 20,000, since each of its requests has about 2,000 input tokens.

Terraform declares the tables of `edge_export` and of the four probe datasets. Each copies its job's schema in the analytics repository exactly, and a job refuses, or fails to load into, a table that differs. So a schema change there needs the same change in `analytics.tf` first. The tables keep deletion protection. `grade`, the topics passes and `call-specs` create their own tables.

Terraform creates each Job with `analytics_jobs_image` and then ignores its image. The `Deploy` workflow moves every Job named in the analytics repository's variable `ANALYTICS_JOBS` to each new image, with `gcloud run jobs update <job> --image <image> --region europe-west1 --project prod-fin-observatory`. A Job that is not named keeps the image it was created with, and a named Job that does not exist fails the deploy. So add a Job's name only after the apply that creates it, and remove it before the Job goes.

Cloud Scheduler starts each Job as `dfo-prod-analytics-scheduler`, through a trigger named `<Job>-tick`. The dbt trigger and the freshness Job exist only while `analytics_dbt_schedule_enabled` is true. The triggers of `repos`, `lighthouse`, `replay`, `citations`, `topics-variables`, `topics-turns`, `topics-specs` and `call-specs` exist only while their entry in `analytics_probes_enabled` is true. All are on in prod except `citations`.

To run a Job outside its schedule, or with other args or settings, start one execution. Overrides need `run.jobs.runWithOverrides` on the Job, which a project owner has:

```sh
gcloud run jobs execute dfo-prod-analytics-dbt --region europe-west1 --project prod-fin-observatory --wait \
  --args='dbt,build,--target,prod,--select,requests_daily'
```

`--args` takes the whole command line, comma-separated, since the image has no entrypoint. `--update-env-vars` changes a setting for that execution alone, such as `DBT_MAXIMUM_BYTES_BILLED` for a dbt run that reads more than 20 GB, or `EDGE_REJECT_OBJECTS` for an edge run that moves past a held batch. The extract records a rejected object, so one execution is enough.

### Switching the Jobs on

The Jobs are on in prod. In a new project, the order is:

1. Apply the apis stack, which creates `dfo-prod-verify-principal` and `dfo-prod-records-principal`, the website stack, which creates the export key, and then this stack with `analytics_jobs_enabled` false. It creates the datasets, the Job accounts and the empty key secrets.
2. Add each key with `gcloud secrets versions add <secret> --data-file=- --project=prod-fin-observatory`, reading the key from stdin: the grader's TypeSafe key, a GitHub token that may search public code, a PageSpeed Insights API key, and the OpenAI and Gemini keys of the citation probe, which skips a provider whose key is unset. The edge logs bucket must exist, with the edge-logs stack's Logpush job writing to it.
3. Let the analytics repository's `Deploy` workflow push the image, and note its sha.
4. Set `analytics_jobs_enabled = true` and `analytics_jobs_image = "europe-west1-docker.pkg.dev/prod-fin-observatory/analytics/dfo-analytics:<sha>"` in `env.auto.tfvars`, merge, and let the apply run. The absence alert of the grader opens within minutes. Run `gcloud run jobs execute dfo-prod-analytics-grade --region europe-west1 --project prod-fin-observatory` to close it.
5. Run each probe's canary ("Switching a probe on"), which also fills its source table: `dbt source freshness` errors on an empty one. Then set `analytics_dbt_schedule_enabled = true`, merge, and let the apply run.

### Switching a probe on

Until its entry in `analytics_probes_enabled` is true, a probe has its Job, account, secrets and tables, and a manual execution works. It has no trigger and no absence alert. To switch one on, such as `citations`:

1. Give its secrets a version (the table under "Analytics jobs").
2. Move the Job to an image with the probe's code.
3. Run one canary with `gcloud run jobs execute <job> --region europe-west1 --project prod-fin-observatory --wait`, or `--async` for `dfo-prod-analytics-citations`, which takes a few hours. Check that it exits 0, that its tables have rows for the expected inputs, and that the values are valid: no error columns set where the run succeeded, and values in range.

   | Probe | Rows to expect |
   | --- | --- |
   | `repos` | `repo_search.runs`, one for each query |
   | `lighthouse` | `lighthouse.results`, one for each attempt on each of the 5 URLs (15 rows), with scores between 0 and 1, and one in `lighthouse.runs` |
   | `replay` | `replay_probe.runs`, one whose status is not a failure, and `slot_results` for the shares sampled |
   | `citations` | `citation_probe.runs`, one for each provider and question, and `answers`, one for each answered ask with `answer_text` filled |
   | `call-specs` | `langfuse_specs.observation_specs`, `read` rows |
   | `topics-variables`, `topics-turns`, `topics-specs` | `topics.variable_topics`, `turn_topics`, `spec_members`, after "Bootstrapping the topics passes" |

4. Set the probe's entry to true in `env.auto.tfvars`, merge, and let the apply run. For `call-specs`, apply within five hours of the canary, the window its absence alert reads.

An analytics change whose models read a probe's tables merges only after those tables exist.

### Bootstrapping the topics passes

The passes have run in prod. Repeat this in a new project, or when every variable needs a label under a new key. Keep the three Jobs out of `ANALYTICS_JOBS` until it has finished, so that a deploy does not move a Job while a pass is part way through.

1. Run `gcloud run jobs execute dfo-prod-analytics-topics-variables --region europe-west1 --project prod-fin-observatory --wait`, one execution at a time. About 202,000 variables at 20,000 a run take at least 11 executions. Stop when `topics.key_complete` has a row with a `catalogue_build` for the current variables key, which a run writes only when no variable is pending under that key:

   ```sql
   SELECT taxonomy_version, model, prompt_hash, catalogue_build, completed_at
   FROM `prod-fin-observatory.topics.key_complete`
   WHERE catalogue_build IS NOT NULL
   ORDER BY completed_at DESC
   LIMIT 1
   ```

   An execution that exits 1 stopped on an outage or a rejected key. Read its log before running another.
2. Run `dfo-prod-analytics-topics-specs` with `--wait` until an execution's log shows no items pending, then `dfo-prod-analytics-topics-turns` the same way. The `specs` pass resolves its first canary against `dfo-prod-apis`, which must serve the spec that the image names in `BOOTSTRAP_SPEC`.
3. Check that all six tables have rows: `variable_topics`, `turn_topics`, `spec_members`, `item_attempts`, `key_complete` and `catalogue_variables`. The last has one row for each variable in the catalogue build that `key_complete` names.
4. Add the three Jobs to `ANALYTICS_JOBS`.
5. Switch each pass on in `analytics_probes_enabled`, only after the analytics models over `topics` have a passing prod dbt build.

## Readers

The principals secret's `readers` object lists the readers of `dfo_reporting` as people. Each gets `READER` on `dfo_reporting`, and `roles/bigquery.jobUser` and `roles/mcp.toolUser` on the project, and no access to the datasets its tables are built from.

Readers and analytics developers share one `roles/bigquery.jobUser` grant per label, since IAM has one binding per member and role. A person in both objects has the same label in each, so removing them from one keeps the role while the other lists them. Plan fails on a label that names different members in the two objects, or a member under two labels.

## Principals secret

The readers and analytics developers live in the secret `dfo-prod-telemetry-principals`, since prod plans run in public GitHub Actions logs. Each value is `group:` or `user:` followed by an address. A service account gets its own Terraform resource in the stack that owns it. The stack does not read the `alerts` object, but the schema requires it with at least one bare address:

```json
{
  "readers": { "team": "group:readers@example.org" },
  "analytics_developers": { "dev-1": "user:dev1@example.org" },
  "alerts": { "team": "alerts@example.org" }
}
```

To create the secret, follow "Writing the secret" in [`infra/modules/principals-secret/README.md`](../../modules/principals-secret/README.md), with `prod-fin-observatory` and `dfo-prod-telemetry-principals`. To change its members, run `scripts/bootstrap-principals.sh edit prod-fin-observatory dfo-prod-telemetry-principals`, then dispatch the apply with `--ref main` and `stack=telemetry`. That page also has the rules the secret must meet, the order for a new key ("Adding a key"), and the relabel order.

## Apply order

Telemetry applies after `foundation`, which lets the applier write this stack's state. With the analytics Jobs on, it also needs the service, bucket and secrets of the `apis` stack and the export key of the `website` stack.

## Made by hand first

- A local backend init, `just ENV=dfo-prod STACK=telemetry bootstrap`, once `foundation` has applied.
- The principals secret `dfo-prod-telemetry-principals` ("Principals secret"). Plan fails while it does not exist.
- The Google groups the secret names. The reader grants fail while a reader group does not exist.
- The Cloud Monitoring Slack channel `one-data-platform-alerts` ("Alerts"). Plan fails while it does not exist.

## After the first apply

- The analytics repository's id in both stacks and its repository variables, as "Analytics repo" shows.
- The analytics Jobs, switched on in the order "Switching the Jobs on" gives.
- In Search Console, under Settings, Bulk data export, a property owner of developmentfinance.org enters the project `prod-fin-observatory`, the dataset `searchconsole`, and the location EU. The first export arrives within 48 hours.
