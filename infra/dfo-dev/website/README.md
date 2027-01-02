# website — the DFO website

The GCP footprint for the DFO website: the Next.js app (frontend plus the Node-level proxy that fronts all API and MCP traffic), built by Ode in its own repo.

## Private network path to Postgres

This stack has a private network path to the shared Cloud SQL instance in `dfo-dev/platform`, through the `consumer-psc-network` module on `10.100.1.0/24`. The instance must also authorise this project on its side; neither half alone grants a connection. The service attachment URI and the PSC DNS name are copied by hand from the platform stack's outputs, so this stack's plan never depends on that stack having applied. Every value below that is "copied" from another stack follows the same rule.

## Cloud Run services

One `cloud-run-service` instance, `dfo-dev-website-staging`. This repo defines the service, and `dfo-website`'s CI owns the image.

The runtime user signs in to the database as the service's own identity over IAM, so there is no password.

The service is reachable only at its `run.app` URL. `allow_unauthenticated` is true because it is the public website. Its runtime account has `roles/run.invoker` on the apis service (`var.apis_service_name`), and the app sends an ID token as that account on its calls there; see "Caller authentication" in the `apis` stack's README.

## Rolling onto a new revision

A secret mounted at `latest` resolves when an instance starts. Running instances keep the value they started with, and instances that start later, on autoscale or restart, read the newest version. To bring every instance onto a new version, roll the service onto a new revision by changing a label:

```
gcloud run services update dfo-dev-website-staging --project dev-fin-observatory \
  --region northamerica-northeast1 --update-labels=rolled-at=$(date +%Y%m%d%H%M%S)
```

The value has the second in it, so two rolls in a row always differ. Terraform ignores revision template labels, so the next apply leaves the label alone. Use the label roll after a secret change: a manual run of dfo-website's `deploy.yml` skips the deploy when the last commit on `dev` touched only docs or prototypes.

## Studio proxy and auth env

The env vars and secrets of the `/api/studio/*` proxy and of better-auth. The `dfo-website` deploy README has the full runtime contract.

`STUDIO_API_BASE` is the `dfo-dev-ai` Cloud Run URL the proxy forwards to, copied from the `ai` stack's `service_url` output.

`STUDIO_TOKEN` is the bearer token the proxy sends to the harness. The `ai` stack creates and rotates it. Rotating it there deletes the old version, and running website instances keep the value they started with, so after the `ai` apply roll the staging service onto a new revision ("Rolling onto a new revision"). Pinning a version here would not close that gap, since the pinned version is the one the rotation deletes.

`BETTER_AUTH_SECRET` is generated here (`auth_secret.tf`), stored as `dfo-dev-website-staging-better-auth-secret`, and mounted pinned to its version, so instances can never disagree on the signing key. To rotate, bump `website_better_auth_secret_version` in `auth_secret.tf`. The app reads a single key, so a rotation signs everyone out and restarts any sign-in in progress. Better Auth's `BETTER_AUTH_SECRETS` supports an overlap period, which would need an app change first.

`CALLER_HMAC_KEY` is the key the `/mcp` proxy HMACs the client IP with, to form the `x-dfo-caller` header it sends to the harness and to `dfo-apis`. The `apis` stack creates and rotates it as `dfo-dev-caller-hmac-key` and mounts it on `dfo-dev-apis` too, so both services name a client by one digest. The mount reads `latest`. A rotation changes every visitor's caller identity, both the `ip:` caller in the combined MCP server's log lines and the frame `writer` on stored frames. "Caller HMAC key" in the `apis` stack README gives the rotation steps.

`TRUSTED_PROXY_HOPS` is omitted while `var.trusted_proxy_hops` is null. The app's default of 0 takes the rightmost `X-Forwarded-For` entry, which Google's front end appends on a bare `run.app` URL. Behind Cloudflare and the Google load balancer the header reads `client, cloudflare-edge, lb`, so the variable takes 2.

`MCP_API_TOKEN` is the bearer token the `/mcp` proxy sends to the harness, whose MCP mounts answer `401` without it. Visitors reach `/mcp` anonymously, so the proxy supplies the token. The `ai` stack creates and rotates the secret, `dfo-dev-mcp-api-token`, and the mount reads `latest`. After a rotation there (a bump of `mcp_api_token_version`), the harness refuses running website instances, so roll the staging service as for `STUDIO_TOKEN`.

`BETTER_AUTH_URL` is the service's public origin, `var.website_url`, written as a literal because a reference to the service's own URL would be a cycle.

`var.ingress` defaults to `INGRESS_TRAFFIC_ALL`. `INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER` makes the `run.app` URL refuse requests that do not arrive through the load balancer. `allow_unauthenticated` stays true under it, because the load balancer calls Cloud Run without an identity token.

`SEARCH_API_BASE` is the `dfo-dev-apis` Cloud Run URL the search, datasets and graph proxies forward to, copied from the `apis` stack's `service_url` output. The app refuses to start in production without it.

`GRAPH_EXPLORER_EMAIL_DOMAINS` is the list of email domains whose verified accounts may open the Graph Explorer, mounted from the secret `dfo-dev-website-staging-graph-explorer-email-domains`, so that a reader's domain stays out of this public repository. The first version has `graph_explorer_placeholder_email_domains`, and later changes to that variable leave the secret alone. Add the full comma-separated list as a new version and roll the service ("Rolling onto a new revision"):

```
printf '%s' 'one.org,partner.example' | gcloud secrets versions add \
  dfo-dev-website-staging-graph-explorer-email-domains \
  --project dev-fin-observatory --data-file=-
```

An empty list admits nobody.

`LIBRARY_ENABLED` is `var.library_enabled`. While false, the Library at `/library` answers 404 to everyone except Library admins (`ADMIN_EMAILS`), who can publish to it and open its pages, and the footer and the sitemap leave it out. Setting it to true makes the Library public on the next apply, with no website rebuild.

`STUDIO_ROUTING_ENABLED` is `var.studio_routing_enabled`. While true, Get Data sends `studio_routing` with each typed question, and the search API's Studio router can move a question that needs analysis into Studio. The search API refuses that field until it serves it, so set the variable true only where that API is live, and false before rolling the API back past it.

`STUDIO_PROMPT_ENABLED` is `var.studio_prompt_enabled`. While true, Studio pages draw the Prompt layout, `/studio?studio=classic` gives a visitor the classic chat layout for the browser session, and `/studio?studio=prompt` returns them. While false every visitor gets the classic layout. The Prompt layout sends `hold_removals`, `apply_change` and other fields that the Studio harness refuses with 422 until it serves them, so set the variable true only where that harness is live.

`TYPESAFE_API_KEY` is the key for TypeSafe's Jev model, which checks each Library publish and text edit against the evergreen rule. The secret, `dfo-dev-typesafe-api-key`, is made by hand and shared with the `apis` stack's search binder. Plan fails while it is missing. The mount reads `latest`, so after adding a version roll the service ("Rolling onto a new revision").

The service starts and serves without a working key, but the Library cannot publish: each publish and text edit answers 503 `evergreen_check_unavailable` and logs `library_evergreen_unavailable` with a `cause` such as `missing_key`, `timeout`, `http` or `model`. The alert "Library publishing closed on dfo-dev-website-staging" opens on any such line and notifies the channel named by `alert_notification_channel`. Its documentation gives the steps.

## Sign-in providers

`/login` offers the providers named in `var.sign_in_providers`: Google, GitHub and Microsoft. Each mounts `<PROVIDER>_CLIENT_ID` and `<PROVIDER>_CLIENT_SECRET` from the hand-made secrets `dfo-dev-website-staging-<provider>-client-id` and `dfo-dev-website-staging-<provider>-client-secret`, and the app offers a provider only when both are set. A listed provider whose secrets are missing fails `plan`.

To add a provider, register its OAuth client, create and fill both secrets, then add its name to the list. The `read -rs` prompts keep the values off the screen and out of shell history:

```
gcloud secrets create dfo-dev-website-staging-<provider>-client-id --project dev-fin-observatory --replication-policy automatic
gcloud secrets create dfo-dev-website-staging-<provider>-client-secret --project dev-fin-observatory --replication-policy automatic
read -rs ID; printf '%s' "$ID" | gcloud secrets versions add dfo-dev-website-staging-<provider>-client-id --project dev-fin-observatory --data-file=-
read -rs SECRET; printf '%s' "$SECRET" | gcloud secrets versions add dfo-dev-website-staging-<provider>-client-secret --project dev-fin-observatory --data-file=-
```

Fill both secrets before the PR merges. A secret with no version passes `plan`, and the new revision then fails to start.

Each provider's callback URL is `https://dfo-dev-website-staging-zms5lj4zhq-nn.a.run.app/api/auth/callback/<provider>`.

- Google: a Web application OAuth client under Google Auth Platform, Clients, in `dev-fin-observatory`. The app requests only `openid`, `email` and `profile`, so any Google account can sign in while the consent screen's publishing status is Testing.
- GitHub: the OAuth App "Development Finance Observatory (staging)", owned by the ONEcampaign organisation. The app requests `read:user` and `user:email`.
- Microsoft: the Entra app registration "Development Finance Observatory" (client ID `07e24f61-0ba9-44ca-9317-939ff95e73e7`) in ONE's tenant, which ONE's IT team administers. It accepts work, school and personal accounts, matching the app's `tenantId: 'common'`, and registers both the staging and `developmentfinance.org` callbacks. The mounted secret is the credential labelled "Staging", which expires on 27 September 2028; rotating it before then needs IT or an app owner.

Rotating a client is a new version on each secret, then a roll onto a new revision ("Rolling onto a new revision"), since the mounts track `latest`.

## PostHog telemetry

`POSTHOG_KEY` and `POSTHOG_HOST` point the app's usage events at the DFO project on PostHog Cloud EU. The key is a project API key, a public write-only token that PostHog designs to ship in client-side JavaScript, so it is a plain value in `env.auto.tfvars`. The org and project are managed in the PostHog UI. The free tier allows one project, so staging and production share it and every event has an `environment` property. To rotate the key (PostHog project settings), change `posthog_key` in each environment's `env.auto.tfvars`.

## Datasets pin principal

`DFO_PRINCIPAL` is the bearer value the app sends as the `x-dfo-principal` header when it pins a dataset version for a snapshot search share. Unset or refused, the call fails and the share still saves, unpinned, so a stale or missing value fails silently.

The secret is created and rotated in the `apis` stack, as `dfo-dev-datasets-pin-principal`, and opens this door alone. This stack takes its id as a plain value (`var.datasets_pin_principal_secret_id`), because a `data` source would fail this stack's plan whenever the `apis` stack had not yet created the secret.

The mount reads `latest`. After a rotation in `apis`, a `terraform apply` here changes nothing, so the value reaches a running instance only on a new revision: a `dfo-website` deploy, or the label roll in "Rolling onto a new revision".

Nobody has to sign in to create a search share, and a snapshot share pins on that visitor's behalf. The value is a shared bearer: where the apis service admits anonymous callers, anyone who learns it can pin as this service can, and pinning has no reverse route. Where the apis service drops `allow_unauthenticated`, only identities with `roles/run.invoker` reach the pin door, and this value is a second check.

## Live-refresh principal

`LIVE_REFRESH_PRINCIPAL` is the bearer value the app sends server-side when a live Studio share opens. It goes in the `x-dfo-principal` header on the `dfo-apis` frame refresh and Presentation render calls, and in `Authorization: Bearer` on the `dfo-ai` `POST /api/studio/refresh` call. It never reaches the browser. Unset or empty, the app offers no Live Data option when a visitor shares a canvas or card.

The secret is created and rotated in the `apis` stack, as `dfo-dev-live-refresh-principal`, and this stack takes its id as a plain value. When both stacks change in one merge, `apply.yml` applies `apis` first.

The mount reads `latest`, so after a rotation in `apis` roll the service ("Rolling onto a new revision").

## Caller principal

`DFO_CALLER_PRINCIPAL` is the value the app sends as `x-dfo-caller-principal` on every `dfo-apis` call, so `dfo-apis` trusts the `x-dfo-caller` digest beside it. Unset, the app sends neither header. The secret is created and rotated in the `apis` stack, as `dfo-dev-caller-principal`, with the same mount and rollout rule as the live-refresh principal.

## Feedback Slack webhook

`FEEDBACK_SLACK_WEBHOOK_URL` is the Slack incoming webhook that `/api/feedback` posts each submission to. Slack issues the URL, so it is added by hand as a version of `dfo-dev-website-staging-feedback-slack-webhook`. The stack creates the secret with a first version of the literal `disabled`, since Cloud Run refuses to start a revision whose secret env var can't be read. The app treats any value that isn't a Slack webhook URL as "notifications off".

To add or rotate the URL, which needs `secretmanager.versions.add` on the project, run this and then roll the service ("Rolling onto a new revision"):

```
printf '%s' 'https://hooks.slack.com/services/…' | gcloud secrets versions add \
  dfo-dev-website-staging-feedback-slack-webhook \
  --project dev-fin-observatory --data-file=-
```

`printf` rather than `echo` keeps a trailing newline out of the stored value. The URL stays in this shell's history, so use a shell with history off if that matters.

## Email sign-in

`/login` also offers sign-in by emailed code, but only when the app has all four settings: a mail transport (`SES_ROLE_ARN`, `SES_REGION` and `SES_TOKEN_AUDIENCE`), `AUTH_EMAIL_FROM`, `TURNSTILE_SITE_KEY` and `TURNSTILE_SECRET_KEY`. A blank value counts as unset. The SES values come from `ses` and the site key from `turnstile_site_key` in `env.auto.tfvars`. `AUTH_EMAIL_FROM` is `DFO Studio <studio@developmentfinance.org>`, the one address the SES role's policy lets the service send as, compared case-sensitively.

Turnstile guards the form. The widget is "DFO website staging" in the ONE Campaign Cloudflare account (Application security, Turnstile). A new hostname for the service must be added to the widget, or the check fails there. The secret key is mounted from `dfo-dev-website-staging-turnstile-secret-key`, whose first version is a single space, which reads as blank and keeps email sign-in off. Add the real key as a new version:

```
read -rs KEY; printf '%s' "$KEY" | gcloud secrets versions add dfo-dev-website-staging-turnstile-secret-key --project dev-fin-observatory --data-file=-
```

Mail goes out through the Amazon SES API in ONE's AWS account (`961128127831`, `us-east-1`), whose infrastructure team owns the AWS side. The service trades its runtime account's Google ID token for temporary AWS credentials, so no AWS key is stored. The role `development-finance-observatory-ses-sender-staging` trusts only `dfo-dev-website-staging-run@dev-fin-observatory.iam.gserviceaccount.com`, with the token audience in `ses.token_audience`. Staging sends real mail from the production address, so sign in there with test inboxes only. Every ONE service shares the account's limit of 20 sends a second, and bounces count against ONE's whole sending reputation. The role names the service account by its unique ID, so recreating the account breaks sending until ONE updates the role's trust policy. Read the ID with:

```
gcloud iam service-accounts describe dfo-dev-website-staging-run@dev-fin-observatory.iam.gserviceaccount.com --project dev-fin-observatory --format='value(uniqueId)'
```

A change to `turnstile_site_key` or `ses` reaches the service through `terraform apply`. A new secret version needs a roll onto a new revision ("Rolling onto a new revision").

## Admin emails

`ADMIN_EMAILS` is the comma-separated, case-insensitive list of verified emails that may open `/admin/api-keys`. Unset, empty or naming nobody, the app has no admins and that page answers 404. The list is private and this repository is public, so it lives in the secret `dfo-dev-website-staging-admin-emails` and is added by hand as a version.

The mount is pinned to `admin_emails_version` in `env.auto.tfvars`, so a new list reaches instances only through a reviewed pull request. Its diff is a version number, which reveals no address, so before approving it the reviewer reads the version it names:

```
gcloud secrets versions access N --secret dfo-dev-website-staging-admin-emails --project dev-fin-observatory
```

Review covers the Terraform path only. Anyone with `run.services.update` on the service, the website's CI deployer and project owners among them, can point the mount at any version with `gcloud run services update`, until the next apply reverts it.

The first version has the literal `none`, which is not an email address, so it admits nobody.

To change the list, add a version with every admin, since each version replaces the whole list. The prompt keeps the list off the screen and out of shell history, and the command prints the new version's name, which ends in its number:

```
read -rs ADMINS; printf '%s' "$ADMINS" | gcloud secrets versions add dfo-dev-website-staging-admin-emails \
  --project dev-fin-observatory --data-file=- --format='value(name)'
```

Then set `admin_emails_version` to that number in a pull request. Merging it rolls a new revision, so no label roll is needed. A removal also takes effect only at that apply, so merge promptly when an admin must lose the page.

Never destroy or disable the first version, even after the pin has moved on, or the version the pin names. `prevent_destroy` stops only a Terraform plan. While the pin names a destroyed version, every new revision, image deploys included, fails to start. So move the pin first.

## API key tag secrets

`API_KEY_TAG_SECRETS` is the comma-separated list of secrets that sign the 8-character tag at the end of every API key. The first entry signs new keys and every entry verifies, so the website's proxy can refuse a made-up key before it reads the key store. A production revision refuses to start without a valid list (each entry at least 32 characters). The stack creates the secret (`dfo-dev-website-staging-api-key-tag-secrets`) and generates its first version, so keys work from the first apply.

Apply this stack before a website that issues keys is deployed. That deploy runs its migration first, and a new revision without `API_KEY_TAG_SECRETS` then refuses to start, which leaves the old revision on the new schema.

The mount is pinned to `api_key_tag_secrets_version` in `env.auto.tfvars`. Rotate by adding versions by hand and moving that value to each in turn. Do not bump the counter in `api_key_tag_secrets.tf`: it would replace the generated version, whose secret signed every key issued so far, and `prevent_destroy` refuses that plan. Keys don't expire, and a secret dropped from the list voids every key it signed, so the old secret keeps verifying until its keys are replaced. The plan and apply workflows run `scripts/check-secret-pins.sh`, which fails unless every version the service mounts by number is `ENABLED`.

Each step below reads its input back from Secret Manager, so it can run from a fresh terminal, and a failed read stops it.

**Step 1: the new secret verifies and the old one still signs.** `CURRENT` is the value of `api_key_tag_secrets_version` today:

```
(
  set -euo pipefail
  SECRET=dfo-dev-website-staging-api-key-tag-secrets PROJECT=dev-fin-observatory CURRENT=1
  OLD=$(gcloud secrets versions access "$CURRENT" --secret "$SECRET" --project "$PROJECT")
  test -n "$OLD"
  case "$OLD" in *,*) echo "version $CURRENT holds more than one secret: finish the last rotation first" >&2; exit 1 ;; esac
  NEW=$(openssl rand -hex 32)
  printf '%s' "$OLD,$NEW" | gcloud secrets versions add "$SECRET" --project "$PROJECT" --data-file=- --format='value(name)'
)
```

The command prints the new version's name, which ends in its number. Set `api_key_tag_secrets_version` to that number in a pull request, and merging it applies the change and rolls a new revision.

**Check before step 2.** Every instance must run the step-1 revision, or a key signed by the new secret reaches an instance that doesn't know it. A step-1 revision that failed to start leaves the last ready revision serving all traffic. Set `STEP1` to the version that step 1 added. The check needs `jq` and stops unless the newest revision is ready, serves all traffic, and mounts that version:

```
(
  set -euo pipefail
  SERVICE=dfo-dev-website-staging PROJECT=dev-fin-observatory REGION=northamerica-northeast1 STEP1=VERSION_FROM_STEP_1
  SVC=$(gcloud run services describe "$SERVICE" --project "$PROJECT" --region "$REGION" --format=json)
  CREATED=$(jq -r '.status.latestCreatedRevisionName' <<<"$SVC")
  READY=$(jq -r '.status.latestReadyRevisionName' <<<"$SVC")
  [ "$CREATED" = "$READY" ] || { echo "the newest revision $CREATED is not ready; $READY is" >&2; exit 1; }
  jq -e --arg r "$READY" '[.status.traffic[] | select((.percent // 0) > 0)] | length == 1 and .[0].revisionName == $r and .[0].percent == 100' <<<"$SVC" >/dev/null \
    || { echo "$READY does not serve all traffic" >&2; exit 1; }
  PIN=$(gcloud run revisions describe "$READY" --project "$PROJECT" --region "$REGION" --format=json \
    | jq -r '.spec.containers[0].env[] | select(.name == "API_KEY_TAG_SECRETS") | .valueFrom.secretKeyRef.key')
  echo "$READY serves all traffic with API_KEY_TAG_SECRETS version $PIN"
  [ "$PIN" = "$STEP1" ] || { echo "the serving pin is $PIN, not $STEP1" >&2; exit 1; }
)
```

**Step 2: the new secret signs.** Set `CURRENT` to the same number as in step 1, the pin before this rotation, and `STEP1` to the version number step 1 printed. The step refuses a `STEP1` that does not start with the secret `CURRENT` has, so a two-secret version from an earlier rotation can't bring back a retired secret:

```
(
  set -euo pipefail
  SECRET=dfo-dev-website-staging-api-key-tag-secrets PROJECT=dev-fin-observatory CURRENT=VERSION_BEFORE_STEP_1 STEP1=VERSION_FROM_STEP_1
  OLD=$(gcloud secrets versions access "$CURRENT" --secret "$SECRET" --project "$PROJECT")
  test -n "$OLD"
  case "$OLD" in *,*) echo "version $CURRENT holds more than one secret: give the pin from before step 1" >&2; exit 1 ;; esac
  PAIR=$(gcloud secrets versions access "$STEP1" --secret "$SECRET" --project "$PROJECT")
  case "$PAIR" in "$OLD",?*) ;; *) echo "version $STEP1 is not version $CURRENT's secret followed by a new one: give the version step 1 added" >&2; exit 1 ;; esac
  NEW=${PAIR#"$OLD",}
  case "$NEW" in *,*) echo "version $STEP1 holds more than two secrets" >&2; exit 1 ;; esac
  printf '%s' "$NEW,$OLD" | gcloud secrets versions add "$SECRET" --project "$PROJECT" --data-file=- --format='value(name)'
)
```

Set `api_key_tag_secrets_version` to the new number in a pull request, as in step 1.

**Step 3: drop the old secret.** Only after every key signed by the old secret is replaced, add a version holding the new secret alone and move `api_key_tag_secrets_version` to it.

Once step 2 is live, roll traffic back only to a revision from step 1 or later. An older one has the old secret alone, and every key signed since step 2 fails on it until traffic returns.

## Tenant databases

`database.tf` has the website's database, `website-staging`, on the shared Cloud SQL instance: accounts, saved views, share links. ADK agent sessions live in the ai stack's database, because ADK creates its schema over whatever connection it gets and the website runtime should have DML only. The runtime user can connect only to this database and has no DDL.

Migrations run as a separate IAM account, the migrator, from a Cloud Run Job that the website's deploy starts. Neither account has a password. Terraform grants the migrator CONNECT and CREATE on this database and CREATE and USAGE on its public schema, and the runtime user USAGE on that schema. USAGE is granted here because a migrator-issued `GRANT USAGE ON SCHEMA public` is a no-op: the migrator has no ownership or grant option. The app's `db/migrations/0000_bootstrap_grants.sql` gives the runtime user DML on the tables the migrator creates, through default privileges.

Never rename the two accounts. Renaming the runtime account strands its table and sequence grants and future default grants. Renaming the migrator strands object ownership and its default privileges. Account rotation waits until Cloud SQL's required memberships and administrator path have been live-tested.

## Event export

`event_export.tf` builds the exporter that copies the website database's `event` table into the BigQuery dataset `website_export` (EU multi-region) every hour. Visitor and user ids leave Postgres only as HMAC-SHA256 under `EXPORT_ID_HMAC_KEY`, and no free text leaves at all. The job creates its `event` table; Terraform owns the dataset and its grants only.

Every tier gets the exporter's account (`dfo-dev-website-stg-export`, `dfo-prod-website-export` in prod) and its database access, because dfo-website's migration that runs `GRANT SELECT ON "event" TO website_export_reader` runs in every tier. Every privilege sits on the NOLOGIN role `website_export_reader`, so the exporter can read exactly what dfo-website's migrations grant that role.

Only `infra/dfo-prod/website/env.auto.tfvars` sets `event_export_enabled = true`. In prod it adds the dataset, the Job `dfo-prod-website-export` with its hourly trigger, and the secret `dfo-prod-website-export-hmac-key`. The website service mounts the same secret as `EXPORT_ID_HMAC_KEY`, pinned to the same version, and HMACs the signed-in user id into the `x-dfo-account` header it sends the Studio harness. The dataset has no `access` blocks, which would drop the grants that other resources add here and in the telemetry stack.

Until dfo-website's deploy moves the Job to its image, an execution fails. The deploy finds the Job through `EXPORT_JOB_WEBSITE`, which `scripts/handoff.sh dfo-prod website` writes. Executions have a 30-minute timeout and no retry, since the next hourly run replaces the same days.

To rotate the hashing key, bump `website_export_hmac_key_version`. The Job and the website service take the new version in the same apply, so every exported user hash and every Studio account digest change together. Only the days the next run reloads have the new hashes, so a rotation also needs the `event` table dropped for a full reload.

## Internal engineering accounts

`INTERNAL_ENG_EMAILS` is the comma-separated list of email addresses and bare domains (`example.org`) whose signed-in users' events the app records with `internal_eng: true`, so analytics can leave engineering use out of usage metrics. Each entry is matched exactly and case-insensitively against a verified email only. The list names staff and this repository is public, so it lives in the secret `dfo-dev-website-staging-internal-eng-emails` and is added by hand as a version.

The first version has the literal `none`, which marks nobody. After the first apply, add the list as a new version with every entry, since each version replaces the whole list. The entries below are placeholders:

```
printf '%s' 'eng@example.org,example.net' | gcloud secrets versions add dfo-dev-website-staging-internal-eng-emails \
  --project dev-fin-observatory --data-file=-
```

The mount tracks `latest`, so then roll the service ("Rolling onto a new revision").

The app sets the flag when it records an event, so a list change reaches new events only. The anonymous events (`share.open`, `embed.view`, `feedback.submit`) have only the email's domain, so on them only a domain entry sets the flag.

## Share migration

`share_migrate_job.tf` builds the Job `dfo-dev-website-staging-share-migrate`, which runs dfo-website's `node dist/migrate-shares.cjs` once to move the website's `share` rows into dfo-apis's Presentation store. For each owned share it mints or reuses the owner's write token in `share_token` and sends its SHA-256 to dfo-apis's share import route. Guest shares go with no digest. A share it cannot import prints `share <id>: <code> <detail>` and the run goes on, then exits 1. Running it again after a fix is safe: it reuses stored tokens, and dfo-apis answers an imported share as unchanged.

The Job runs as the service's runtime account and database user. It reads `latest` of the `apis` stack's `dfo-dev-share-import-principal`, and has a one-hour timeout and no retry.

Until dfo-website's deploy moves the Job to its image, an execution fails. The deploy finds the Job through `SHARE_MIGRATE_JOB_WEBSITE`, which `scripts/handoff.sh dfo-dev website` writes. Once dfo-apis serves the import route and the deploy has moved the image, run:

```bash
gcloud run jobs execute dfo-dev-website-staging-share-migrate \
  --region=northamerica-northeast1 --project=dev-fin-observatory --wait
```

On exit 1, read the `share <id>:` lines in the execution's logs, fix the cause, and run it again. Then run `normalise-recipes` on `dfo-dev-datasets-maintenance` (see the `apis` stack's README). The Job, the import route and its principal are removed once prod's shares are migrated.

## Library share check

`library_share_check.tf` builds the Job `dfo-dev-website-staging-library-share-check`, which runs dfo-website's `node dist/check-library-shares.cjs` every day at 06:00 UTC. It reads each published Library artifact's share, slot cards and slot rows from dfo-apis as the Library page does. Each failed read logs one JSON line with `event` `library_share_check_failed`, and the run exits 1 when any artifact fails or the run cannot run. dfo-website's `docs/development.md` ("Library share check") lists the failure classes. The Job uses the website's `V2_COMPONENTS_ENABLED` and `V2_VERSIONS_ENABLED` settings and its `LIVE_REFRESH_PRINCIPAL` mount, so its share reads switch with the service.

The Job runs as the service's runtime account and has no retry, since the check rereads a transient failure itself. It exists in both environments, since Library admins publish while `library_enabled` is false.

The Job also runs the website's part of an identity snapshot, once a website release that has the collector has moved its image. The Job's command is already `node`, so an execution's `--args` start with `dist/collect-identity-references.cjs`. A failed collector run counts as a failed share check and opens the alert "Library share check failed", which notifies no one here. A completed one holds the alert "Library share check not running" off for up to 26 hours, even while the daily check is paused. `reference_parts.tf` lets the runtime account create objects under `website-identity-references/` in `dev-fin-observatory-datasets-working`. It cannot read, list, overwrite or delete them, and the bucket deletes each part after 30 days. dfo-apis' `deploy/README.md` gives the command.

The alert policy "Library share check failed on dfo-dev-website-staging" opens on any failure line, and on any failed execution, which catches a run that dies before it logs. The policy "Library share check not running on dfo-dev-website-staging" opens when 26 hours pass with no completed execution of the Job, whatever its result, such as when the Scheduler is paused. It also opens within minutes of its creation and closes after the first completed run. Both notify the channel named by `alert_notification_channel`. That is null here, so in dfo-dev the incidents show in Cloud Monitoring and notify no one.

Until dfo-website's deploy moves the Job to its image, an execution fails and opens the alert. The deploy finds the Job through `LIBRARY_SHARE_CHECK_JOB_WEBSITE`, which `scripts/handoff.sh dfo-dev website` writes. To run the check by hand:

```bash
gcloud run jobs execute dfo-dev-website-staging-library-share-check \
  --region=northamerica-northeast1 --project=dev-fin-observatory --wait
```

## Conversation erasure

`conversation_erase.tf` builds the Job `dfo-dev-website-staging-conversation-erase`, which runs every day at 06:30 UTC. It has the harness erase its copy of each deleted Studio conversation (dfo-website `docs/development.md`, "Conversation erasure").

`conversation_erase_enabled` is false by default, which pauses the daily trigger and disables the alert. Set it to true once the website image with the job and the harness with `POST /api/studio/erase` are live, and start the Job once by hand, since the alert is open until the first successful run.

`conversation_erase_apply` is false by default, and the run then only counts what is due. Setting it to true is permanent, and the first two runs erase every conversation deleted so far. Read the counts first, in the `conversation_erase_summary` line of the last run.

After the apply, run `scripts/handoff.sh dfo-dev website`, which writes `CONVERSATION_ERASE_JOB_WEBSITE`. The website's deploy fails its configuration check without it. The alert "Conversation erasure not succeeding" opens after 26 hours with no successful run.

## Docs corpus bucket

`docs_corpus.tf` builds the bucket `dfo-dev-docs-corpus-dev-fin-observatory`, which has an immutable copy of each corpus version under `versions/<version>/`, and `current.json`, a pointer to the live version that the website polls. The bucket has no lifecycle rule, since an age rule would delete the live version after 90 days without a publish. The publisher prunes old versions only once a version is marked good, and then keeps the live, previous and marked ones. The default seven-day soft delete can restore an object pruned by mistake. The service gets the bucket name as `DOCS_BUCKET`.

The service account `dfo-dev-docs-publisher` has `roles/storage.objectUser` on this bucket alone. Only a GitHub Actions job in `DevelopmentFinanceObservatory/docs` that runs on `refs/heads/dev` and declares the GitHub Environment `corpus-staging` can impersonate it. `dfo_docs_repository_id` is copied from `foundation`'s `github_repositories["docs"].id`, because the pool admits only listed ids.

Production serves a corpus version only after staging has published it. The promote job of dfo-docs (`dfo-docs-publish promote --from <staging bucket> --bucket <prod bucket>`, in the GitHub Environment `corpus-production`) runs as `dfo-prod-docs-publisher` and copies the version out of this bucket, on which that account has `roles/storage.objectViewer`. Its email is `docs_corpus_promoter_service_account` in `env.auto.tfvars`, copied from the dfo-prod website stack's `docs_publisher_service_account` output. IAM refuses a binding for an account that does not exist, so that stack must have created the account first, and the variable is null until then. The stack refuses it on the production tier.

The alert "Docs corpus version refused on dfo-dev-website-staging" opens when the service refuses a version, and its documentation gives the steps. An uptime check calls `/api/docs/corpus` every five minutes, so the pointer is checked without visitors too.

### Seeding the staging corpus

The website needs a corpus in this bucket before a revision that reads `DOCS_BUCKET` takes traffic: with an empty bucket it starts and `/docs` fails. The docs repository's publish job runs only from its `dev` branch. To publish by hand, an operator who can write objects in the bucket runs, from a checkout of the docs repository:

```bash
uv run python scripts/build.py --out published --site-out published-site
uv run dfo-docs-publish --site-out published-site --bucket gs://dfo-dev-docs-corpus-dev-fin-observatory
```

Then deploy the website, check that `/docs`, a page and its `.md` twin answer 200, that `/api/docs/corpus` answers 200 with `live_version` equal to the published version, and that the service logs `docs_corpus_loaded` without `docs_corpus_refused`, and mark the version good, which also lets later publishes prune:

```bash
uv run dfo-docs-publish mark-good --bucket gs://dfo-dev-docs-corpus-dev-fin-observatory
```

## Visitor token signing

Publish the private P-256 JWK with its `kid` out of band to `dfo-dev-token-signing-key`. Set `token_signing_key_version` to its numeric version only after the API accepts the matching public key. Only the website runtime gets the signing key. The issuer is `https://dfo-dev.tokens.developmentfinance.org` and the audience is `api.developmentfinance.org`. Keep the versions needed by revisions within the rollback window. Setting a signing version supplies the signer configuration without opening visitor token routes.

## v2 switches

[docs/switch-to-v2.md](../../../docs/switch-to-v2.md) gives the order in which `website_v2` turns on and back, with the API and the assistant. All switches default to off, and `scripts/v2-switch-order.test.sh` accepts three sets: none, the four that stay on for good, and all ten. Guest registration uses the existing Turnstile keys and caller HMAC, with `guest_issue_daily_max` defaulting to five per address per UTC day. Even deletion of an account with no components records a fence that older images cannot honour.

Use `v1_route_notices` for notices by route group. Give each notice a UTC `deprecated_at` and an optional `sunset_at`. An empty map sends no headers. `v1_route_retirements` closes a group early, and the switch leaves it empty. Terraform reconciles these values with the other service settings.
