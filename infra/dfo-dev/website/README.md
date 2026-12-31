# website — the DFO website

The GCP footprint for the DFO website: the Next.js app (frontend plus the Node-level proxy that fronts all API and MCP traffic), built by Ode in its own repo.

## Private network path to Postgres

This stack owns its private network path to the shared Cloud SQL instance in `dfo-dev/platform`, via the `consumer-psc-network` module. That path is a dedicated VPC, a `10.100.1.0/24` subnet, a reserved internal address, a Private Service Connect endpoint against the instance's service attachment, and a private DNS zone resolving the instance's PSC name to that address. The instance authorises this project on its side. This stack's endpoint is the other half, and neither one alone grants a connection.

The service attachment URI and the PSC DNS name are both copied in as literal values from the platform stack's own outputs rather than read through remote state, so this stack's plan never depends on the platform stack having applied. See `infra/modules/consumer-psc-network/README.md` for the reasoning and the full subnet range table.

## Cloud Run services

One `../../modules/cloud-run-service` instance, `dfo-dev-website-staging`. `dfo-website` deploys `staging` to it. Ownership follows the `ai` stack: this repo defines the service, that repo's CI owns the image.

It sits in `dev-fin-observatory`. That is not the staging environment stand-up tracked in #14 and #19, which covers a separate `infra/dfo-staging` root with its own state and applier. A service in an existing stack needs none of it.

The service's env vars carry the host, database name, runtime user and instance connection name for its own database. No password. The runtime user authenticates as the service's own identity over IAM auth. The service carries direct VPC egress onto `module.psc_network`'s subnet, the private path to the tenant database below.

The service has no domain mapping, so it is reachable only at its generated `run.app` URL. `allow_unauthenticated` is true because the service is the public website. `google_cloud_run_v2_service_iam_member.website_apis_invoker` in `main.tf` grants its runtime account `roles/run.invoker` on the apis service, named by `var.apis_service_name`, a plain value copied from the `apis` stack's `service_name` output. The app sends an ID token as that account on its calls to the apis service; see "Caller authentication" in the `apis` stack's README.

## Rolling onto a new revision

A secret mounted at `latest` resolves when an instance starts. Running instances keep the value they started with, and instances that start later, on autoscale or restart, read the newest version. To bring every instance onto a new version, roll the service onto a new revision by changing a label:

```
gcloud run services update dfo-dev-website-staging --project dev-fin-observatory \
  --region northamerica-northeast1 --update-labels=rolled-at=$(date +%Y%m%d%H%M%S)
```

The value carries the second, so two rolls in a row always differ. The `cloud-run-service` module ignores revision template labels, so the next `terraform apply` leaves the label alone. Use the label roll after a secret change: a manual run of dfo-website's `deploy.yml` applies the same path filter as a push, and skips the deploy when the last commit on `dev` touched only docs or prototypes.

## Studio proxy and auth env

The service (`module.website_service`, named `dfo-dev-website-staging` from `var.namespace` and `var.tier`) carries the env vars and secrets its `/api/studio/*` proxy and better-auth session handling need, per the `dfo-website` deploy README's runtime env contract.

`STUDIO_API_BASE` is the `dfo-dev-ai` Cloud Run URL the proxy forwards to, set from `var.studio_api_base`. That value is copied from the `ai` stack's `service_url` output rather than read through remote state, the same rationale `var.dfo_apis_url` records in the `ai` stack.

`STUDIO_TOKEN` is the bearer token the proxy sends to the harness. The secret belongs to the `ai` stack, created in `infra/dfo-dev/ai/studio_token.tf`. This stack reads it through a plain `data "google_secret_manager_secret"` source, the same cross-stack pattern `ai/main.tf` and `apis/main.tf` use for their Gemini key secrets. It isn't version-pinned, since the `ai` stack owns rotation and this stack holds no version resource of its own to pin against. Rotating it in the `ai` stack deletes the old version, and running website instances keep the value they started with, so after the `ai` apply roll the staging service onto a new revision (see "Rolling onto a new revision"). Pinning a version here would not close that gap: the pinned version is the one the rotation deletes.

`BETTER_AUTH_SECRET` is generated here, in `auth_secret.tf`, with the same ephemeral-`random_password`-plus-write-only-version-plus-counter shape as `studio_token.tf` in the `ai` stack. It's stored as `dfo-dev-website-staging-better-auth-secret` and mounted pinned to its version, so warm and new instances can never disagree on the signing key during a rotation. Rotation means bumping `website_better_auth_secret_version` in `auth_secret.tf`. The app reads a single key, so a rotation signs everyone out and restarts any sign-in in progress. Better Auth's `BETTER_AUTH_SECRETS` supports an overlap period, which would need an app change first.

`CALLER_HMAC_KEY` is the key the `/mcp` proxy HMACs the client IP with to form the `x-dfo-caller` header it sends to the harness and to `dfo-apis`. The `apis` stack creates and rotates it in `caller_hmac_key.tf`, as `dfo-dev-caller-hmac-key`, and mounts it on `dfo-dev-apis` as `DFO_CALLER_HMAC_KEY`, so both services name a client by one digest. This stack reads it through `var.caller_hmac_key_secret_id`, the same cross-stack pattern as `var.live_refresh_principal_secret_id` below, and the mount reads `latest`. Every rotation changes every visitor's caller identity. That identity is the `ip:` caller in the combined MCP server's request log lines and the frame `writer` that data-mcp and analysis-mcp record on stored frames, so both show a new value for the same visitor after a rotation. The apply that moved the key from this stack to `apis` changed it once in the same way, and destroyed the old `dfo-dev-website-staging-caller-hmac-key`, which needs the `allow-destroy` label on its pull request. "Caller HMAC key" in the `apis` stack README gives the rotation steps.

`TRUSTED_PROXY_HOPS` is set from `var.trusted_proxy_hops` and omitted while that is null. The app's default of 0 takes the rightmost `X-Forwarded-For` entry, which is the one Google's front end appends on a bare `run.app` URL. Behind Cloudflare and the Google load balancer the header reads `client, cloudflare-edge, lb`, so the client sits 2 hops from the right and the variable takes 2.

`MCP_API_TOKEN` is the bearer token the `/mcp` proxy sends to the harness, whose MCP mounts (`/mcp/data`, `/mcp/analysis`, `/mcp/presentation`) answer `401` without it. Visitors reach `/mcp` anonymously, so the proxy supplies the token. The secret is `dfo-dev-mcp-api-token`, created in `infra/dfo-dev/ai/mcp_token.tf`. This stack reads it through a `data "google_secret_manager_secret"` source, the same pattern as `STUDIO_TOKEN`, and the `cloud-run-service` module grants the website's runtime service account `secretAccessor` on it. The mount reads `latest`, since the `ai` stack owns rotation. After a rotation there (a bump of `mcp_api_token_version`), running website instances keep the old token and the harness refuses it, so roll the staging service onto a new revision as the `STUDIO_TOKEN` paragraph describes.

`BETTER_AUTH_URL` is the staging service's own public origin, set from `var.website_url`. A module self-reference to `module.website_service.service_url` would cycle, so this value is the same `run.app` URL copied in as a literal instead.

`var.ingress` (default `INGRESS_TRAFFIC_ALL`) is passed to the `cloud-run-service` module. `INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER` makes the `run.app` URL refuse requests that do not arrive through the global external Application Load Balancer. `allow_unauthenticated` stays true under it, because the load balancer's serverless NEG calls Cloud Run without an identity token.

`SEARCH_API_BASE` is the `dfo-dev-apis` Cloud Run URL the search, datasets and graph proxies forward to, set from `var.search_api_base` and copied from the `apis` stack's `service_url` output. The app refuses to start in production without it.

`GRAPH_EXPLORER_EMAIL_DOMAINS` is the list of email domains whose verified accounts may open the Graph Explorer, mounted from the secret `dfo-dev-website-staging-graph-explorer-email-domains` (`graph_explorer_domains.tf`). The list sits in a secret so that a reader's own domain stays out of this public repository. The first version holds `graph_explorer_placeholder_email_domains`, and later changes to that variable leave the secret alone; add the full comma-separated list as a new version and roll the service ("Rolling onto a new revision"):

```
printf '%s' 'one.org,partner.example' | gcloud secrets versions add \
  dfo-dev-website-staging-graph-explorer-email-domains \
  --project dev-fin-observatory --data-file=-
```

An empty list admits nobody.

`LIBRARY_ENABLED` is `var.library_enabled` as `true` or `false`. While false, the Library at `/library` answers 404 to everyone except Library admins (`ADMIN_EMAILS`), who can publish to it from the Studio and open its pages to build its content. The footer and the sitemap leave it out. Setting it to true makes the Library public on the next apply, with no website rebuild.

`STUDIO_ROUTING_ENABLED` is `var.studio_routing_enabled` as `true` or `false`. While true, Get Data sends `studio_routing` with each typed question, and the search API's Studio router can move a question that needs analysis into Studio or offer Studio beside the data. The search API refuses that field until it serves it, so set the variable true only where that API is live, and false before rolling the API back past it. An unset value is off.

`STUDIO_PROMPT_ENABLED` is `var.studio_prompt_enabled` as `true` or `false`. While true, Studio pages draw the Prompt layout, a visitor who opens `/studio?studio=classic` gets the classic chat layout for the browser session, and `/studio?studio=prompt` returns them to the Prompt layout. While false every visitor gets the classic layout, whatever cookie the browser holds. The Prompt layout sends `hold_removals`, `apply_change` and other fields that the Studio harness refuses with 422 until it serves them, so set the variable true only where that harness is live. An unset value is off.

`TYPESAFE_API_KEY` is the key for TypeSafe's Jev model, which holds each Library publish and text edit to the evergreen rule. The secret is `dfo-dev-typesafe-api-key`, made by hand and shared with the `apis` stack, whose search binder reads it too. This stack reads it through a `data "google_secret_manager_secret"` source, so plan fails while it is missing, and the `cloud-run-service` module grants the runtime account `secretAccessor` on it. The mount reads `latest`, as the `apis` service's does. After adding a version, roll the service onto a new revision ("Rolling onto a new revision").

The service starts and serves without a working key, so the key need not be in place before a website release. The Library cannot publish without it: each publish and text edit answers 503 `evergreen_check_unavailable` and logs `library_evergreen_unavailable` with a `cause` such as `missing_key`, `timeout`, `http` or `model`. `library_evergreen_alert.tf` counts those lines in the log-based metric `dfo-dev-website-staging-library-evergreen-unavailable`, and the policy "Library publishing closed on dfo-dev-website-staging" opens on any one of them and notifies the channel named by `alert_notification_channel`. Its documentation gives the steps to read the cause and check the secret's versions.

## Sign-in providers

Sign-in is social-only, so `/login` offers exactly the providers named in `local.sign_in_providers` (`sign_in_providers.tf`): Google, GitHub and Microsoft. Each provider mounts `<PROVIDER>_CLIENT_ID` and `<PROVIDER>_CLIENT_SECRET` from the hand-created secrets `dfo-dev-website-staging-<provider>-client-id` and `dfo-dev-website-staging-<provider>-client-secret`. The app offers a provider only when both are set, so each provider mounts as a pair. The stack reads the secrets through `data` sources, so a listed provider whose secrets are missing fails `plan`, and a PR cannot merge into a state where the service can't start new revisions.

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

Rotating a client is a new version on each secret. The mounts track `latest`, but running instances keep the value they started with, so roll the service onto a new revision afterwards (see "Rolling onto a new revision").

## PostHog telemetry

`POSTHOG_KEY` and `POSTHOG_HOST` point the app's usage telemetry (the curated event list the telemetry plan describes; events, not pageview autocapture) at the DFO project on PostHog Cloud EU. The key is a project API key, a public write-only token that PostHog designs to ship in client-side JavaScript, so it is a plain env var set in `env.auto.tfvars`, not a Secret Manager entry; anyone holding it can send events but read nothing. The org and project are managed in the PostHog UI (org owned by ONE/Ode, EU region, free tier at setup time), not by Terraform. The free tier allows one project, so staging and production share it and every event carries an `environment` property; rotating the key (PostHog project settings) is a `posthog_key` change in each environment's `env.auto.tfvars` plus the usual new-revision roll.

## Datasets pin principal

`DFO_PRINCIPAL` is the bearer value the app sends as the `x-dfo-principal` header on its server-side `POST /api/datasets/{spec_id}/{content_version}/pin` call, in `createSearchShare`'s snapshot path (`src/lib/search/searchShare.ts` in `dfo-website`). Unset or refused, that call fails and the module catches the error: the snapshot share still saves, unpinned, so a stale or missing value fails silently rather than surfacing to the visitor.

The secret is created and rotated in the `apis` stack, as `dfo-dev-datasets-pin-principal`, and is this door's only value: the datasets publish door reads a separate secret. This stack reads it through `var.datasets_pin_principal_secret_id`, a plain value copied from the `apis` stack's secret id, the same cross-stack pattern `var.datasets_first_party_principal_secret_id` in the `ai` stack records — not a `data "google_secret_manager_secret"` source like `STUDIO_TOKEN` above, because a data source resolves against live state at plan time, so this stack's plan would fail whenever the `apis` stack had not yet created the secret.

The mount reads `latest` rather than a pinned version: this stack holds no version resource of its own to pin against, and the `apis` stack owns rotation. A `terraform apply` here is a no-op after a rotation in `apis` — this stack's own configuration hasn't changed — so the value only reaches a running instance on a new revision: a `dfo-website` deploy of the `staging` branch, or `gcloud run services update dfo-dev-website-staging --region northamerica-northeast1 --update-labels=pin-principal-rotated=<n>` to force one without a new image.

Any visitor can reach this call: `allow_unauthenticated = true` above means nobody has to sign in to create a search share, and a snapshot share's capture step mints and pins on that visitor's behalf. The value is a shared bearer, the same exposure the `apis` stack's README records for the publish door: while the apis service admits anonymous callers, anyone who learns it can pin the same as this service can, and pinning has no reverse route. Once the apis service drops `allow_unauthenticated`, only identities holding `roles/run.invoker` on it reach the pin door at all, and this value becomes a second check.

## Live-refresh principal

`LIVE_REFRESH_PRINCIPAL` is the bearer value the app sends server-side when a live Studio share opens. It goes in the `x-dfo-principal` header on the `dfo-apis` frame refresh and Presentation render calls, and in `Authorization: Bearer` on the `dfo-ai` `POST /api/studio/refresh` call. It never reaches the browser. Unset or empty, the app offers no Live Data option when a visitor shares a canvas or card.

The secret is created and rotated in the `apis` stack, as `dfo-dev-live-refresh-principal`. This stack reads it through `var.live_refresh_principal_secret_id`, a plain value copied from that stack's secret id, the same cross-stack pattern as `var.datasets_pin_principal_secret_id` above. When both stacks change in one merge, `apply.yml` applies `apis` first, since it lists `apis` as a producer stack.

The mount reads `latest`, so the value reaches a running instance only on a new revision after a rotation in `apis`. A `dfo-website` deploy of the `staging` branch creates one, and `gcloud run services update dfo-dev-website-staging --region northamerica-northeast1 --update-labels=live-refresh-principal-rotated=<n>` forces one without a new image.

## Caller principal

`DFO_CALLER_PRINCIPAL` is the value the app sends as `x-dfo-caller-principal` on every `dfo-apis` call, so `dfo-apis` trusts the `x-dfo-caller` digest beside it. Unset, the app sends neither header. The secret is created and rotated in the `apis` stack, as `dfo-dev-caller-principal`, and this stack reads it through `var.caller_principal_secret_id`, the same cross-stack pattern as `var.live_refresh_principal_secret_id` above. The mount reads `latest`, so a rotation reaches a running instance only on a new revision, as for the live-refresh principal.

## Feedback Slack webhook

`FEEDBACK_SLACK_WEBHOOK_URL` is the Slack incoming webhook the app's `/api/feedback` endpoint posts each submission to. Slack issues the URL, so unlike `BETTER_AUTH_SECRET` it can't be generated here: `feedback_webhook.tf` owns the secret container (`dfo-dev-website-staging-feedback-slack-webhook`) and the mount, and the URL itself is added out-of-band as a version. The mount tracks `latest` (a pinned version would point at whatever Terraform knew about, which is never the real URL), and a placeholder first version with the literal `disabled` guarantees the mount always resolves, since Cloud Run refuses to start a revision whose secret env var can't be read. The app treats any value that isn't a Slack webhook URL as "notifications off", so the placeholder is inert.

Adding or rotating the URL (webhook leaked, channel changed, Slack app reinstalled) is one command for anyone with `secretmanager.versions.add` on the project, plus a roll onto a new revision so running instances pick it up:

```
printf '%s' 'https://hooks.slack.com/services/…' | gcloud secrets versions add \
  dfo-dev-website-staging-feedback-slack-webhook \
  --project dev-fin-observatory --data-file=-
```

`printf` rather than `echo` keeps a trailing newline out of the stored value, and passing the URL via stdin keeps it out of shell history less than an argument would, but not out of this machine's history entirely; run it from a shell with history off if that matters. Running website instances keep the value they started with, so after adding a version roll the service onto a new revision (see "Rolling onto a new revision").

## Email sign-in

`/login` also offers sign-in by emailed code, but only when the app has all four settings: a mail transport (`SES_ROLE_ARN`, `SES_REGION` and `SES_TOKEN_AUDIENCE`), `AUTH_EMAIL_FROM`, `TURNSTILE_SITE_KEY` and `TURNSTILE_SECRET_KEY`. `email_sign_in.tf` sets `AUTH_EMAIL_FROM` to `DFO Studio <studio@developmentfinance.org>`, the one address the SES role's policy lets the service send as, compared case-sensitively. The SES values come from the `ses` object in `env.auto.tfvars`, the Turnstile site key from `turnstile_site_key`, which defaults to null, and the Turnstile secret key from a secret. The app trims every value and treats a blank one as unset, and a transport missing any of the three SES values counts as no transport, so email sign-in stays off until every value exists.

Turnstile guards the form. The widget is "DFO website staging" in the ONE Campaign Cloudflare account (Application security, Turnstile), for this service's run.app host, and `env.auto.tfvars` holds its site key as `turnstile_site_key`. The site key is public, since the login page renders it. A new hostname for the service must be added to the widget, or the check fails there. The secret key is mounted from `dfo-dev-website-staging-turnstile-secret-key`, whose container the stack creates with a placeholder first version holding a single space. Cloud Run refuses a revision whose secret env var can't be read, and the mount tracks `latest`, so the secret must always have a version. A single space reads as blank, so the placeholder keeps email sign-in off whatever else is set. Add the real key as a new version, which then becomes `latest`:

```
read -rs KEY; printf '%s' "$KEY" | gcloud secrets versions add dfo-dev-website-staging-turnstile-secret-key --project dev-fin-observatory --data-file=-
```

Mail goes out through the Amazon SES API in ONE's AWS account (`961128127831`, `us-east-1`), whose infrastructure team owns the AWS side. The service trades its runtime service account's Google ID token for temporary AWS credentials, so no AWS key is stored. The role `development-finance-observatory-ses-sender-staging` trusts only `dfo-dev-website-staging-run@dev-fin-observatory.iam.gserviceaccount.com`, and only with the token audience `development-finance-observatory-staging`, which `env.auto.tfvars` sets as `ses.token_audience`. Staging sends real mail from the production address, so sign in there with test inboxes only. Every ONE service shares the account's limit of 20 sends a second, and bounces count against ONE's whole sending reputation. Google ID tokens name a service account by its unique ID, so recreating the runtime service account breaks sending until ONE updates the role's trust policy. Read the ID with:

```
gcloud iam service-accounts describe dfo-dev-website-staging-run@dev-fin-observatory.iam.gserviceaccount.com --project dev-fin-observatory --format='value(uniqueId)'
```

Running instances keep the values they started with. A change to `turnstile_site_key` or `ses` reaches the service through `terraform apply`, which creates a new revision. A new secret version needs a roll onto a new revision (see "Rolling onto a new revision").

## Admin emails

`ADMIN_EMAILS` is the comma-separated, case-insensitive list of verified emails that may open the website's admin page, `/admin/api-keys`. Unset, empty or naming nobody, the app has no admins and that page answers 404. The list is private and this repository is public, so it lives in Secret Manager: `admin_emails.tf` owns the secret container (`dfo-dev-website-staging-admin-emails`) and the mount, and the list itself is added out-of-band as a version. The `cloud-run-service` module grants the website's runtime service account `roles/secretmanager.secretAccessor` on it, as it does for every secret in `secret_env_vars`, so nothing else needs granting.

The mount is pinned to `admin_emails_version` in `env.auto.tfvars`, as the tag secret is, so a new list reaches instances only through the revision that the apply of a new value creates, and each change made through Terraform goes through a reviewed pull request. The diff of that pull request is a version number, which reveals no address, so before approving it the reviewer reads the version it names:

```
gcloud secrets versions access N --secret dfo-dev-website-staging-admin-emails --project dev-fin-observatory
```

Review covers the Terraform path only. Anyone with `run.services.update` on the service, the website's CI deployer (`roles/run.developer`) and project owners among them, can point the mount at any version with `gcloud run services update`, since the runtime service account can read every version of the secret. That change stays live until the next apply of this stack reverts it.

The first version, which the stack creates and the pin starts at, holds the literal `none` and keeps the mount resolvable, since Cloud Run refuses to start a revision whose secret env var can't be read. `none` is not an email address, so it admits nobody.

To change the list, add a version holding every admin, since each version replaces the whole list. The prompt keeps the list off the screen and out of shell history, and the command prints the new version's name, which ends in its number:

```
read -rs ADMINS; printf '%s' "$ADMINS" | gcloud secrets versions add dfo-dev-website-staging-admin-emails \
  --project dev-fin-observatory --data-file=- --format='value(name)'
```

`printf` rather than `echo` keeps a trailing newline out of the stored value. Then set `admin_emails_version` to that number in a pull request. Merging it applies the change and rolls a new revision, which every instance then runs, so no label roll is needed. A removal also takes effect only at that apply, so merge the pull request promptly when an admin must lose the page.

Never destroy or disable the first version, even after the pin has moved on. `prevent_destroy` in `admin_emails.tf` stops only a Terraform plan from replacing it, not a `gcloud secrets versions destroy` or a console click. The provider drops a destroyed version from state, so the next apply writes a fresh `none` version, and while the pin is still `1` it names a version no revision can read, so every new revision, image deploys included, fails to start. For the same reason, never destroy or disable the version the pin names; move the pin first.

## API key tag secrets

`API_KEY_TAG_SECRETS` is the comma-separated list of secrets that sign the 8-character tag at the end of every API key. The first entry signs new keys and every entry verifies, so the website's proxy can refuse a made-up key before it reads the key store. A production revision refuses to start without a valid list (each entry at least 32 characters). `api_key_tag_secrets.tf` owns the secret (`dfo-dev-website-staging-api-key-tag-secrets`) and generates its first version with the same ephemeral-`random_password`-plus-write-only-version shape as `auth_secret.tf`, so the value never lands in Terraform state and keys work from the first apply. The secret is separate from `BETTER_AUTH_SECRET`, so rotating that one leaves keys alone.

Apply this stack to `dfo-dev` before the dfo-website change that issues keys (website#143) reaches staging. That deploy runs its migration first and then updates the image, and the new revision refuses to start without `API_KEY_TAG_SECRETS`, leaving staging on the old revision with the new schema.

The mount is pinned to `api_key_tag_secrets_version` in `env.auto.tfvars`, so a new version reaches instances only through the revision that the apply of a new value creates. Rotate by adding versions by hand and moving that value to each in turn. A bump of the counter in `api_key_tag_secrets.tf` would replace the generated version, whose secret signed every key issued so far, and `prevent_destroy` refuses that plan. Keys don't expire, and a secret dropped from the list voids every key it signed, so the old secret keeps verifying until its keys are replaced. Plan checks the pin only for format, so the plan and apply workflows also run `scripts/check-secret-pins.sh`, which fails unless every version the service mounts by number is `ENABLED`. It reads version metadata only.

Each step below runs in a subshell under `set -euo pipefail`, so a failed read stops it without closing your terminal. Each reads its input back from Secret Manager, so a step can run from a fresh terminal.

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

**Check before step 2.** Every instance must run the step-1 revision, or a key signed by the new secret reaches an instance that doesn't know it. A step-1 revision that failed to start leaves the last ready revision serving all traffic, so the check also requires the newest revision created to be the ready one, and the serving revision to mount the version step 1 added. Set `STEP1` to that version number. The check needs `jq`, prints the serving revision and its pin, and stops on any mismatch:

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

**Step 2: the new secret signs.** Set `CURRENT` to the same number as in step 1, the pin before this rotation, and `STEP1` to the version number step 1 printed. Left as they are, the reads fail and the step stops. The step refuses a `STEP1` that does not start with the secret `CURRENT` holds, so a two-secret version from an earlier rotation can't bring back a retired secret:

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

Steps 1 and 2 keep both secrets verifying on every instance, so no instance meets a key signed by a secret it doesn't know.

Rolling traffic back to a revision older than step 1, in the console or with `gcloud run services update-traffic`, puts instances back on the old secret alone. Every key signed since step 2 then fails on them until traffic returns to a revision that holds the new secret. Once step 2 is live, roll back only to a revision from step 1 or later.

## Tenant databases

`database.tf` holds the website's database on the shared Cloud SQL instance from the `platform` stack: accounts, saved views, share links. ADK agent sessions live in the ai stack's own tenant database instead (#155), because ADK creates its schema over whatever connection it gets and the website runtime should hold DML only.

The website's database is `website-staging`. Its runtime user holds CONNECT only on that database and no DDL.

Schema management runs through an IAM service account, the migrator: a Job's target database is only an env var its container reads, so the migrator identity is what actually keeps the Job's DDL scoped to the `website-staging` database. The migrator carries no password and nothing sits in Secret Manager. Terraform grants it CONNECT and CREATE on only its own database, plus CREATE and USAGE on that database's public schema, and grants that same schema USAGE to the runtime user too. Nothing else is granted here. USAGE lives in Terraform rather than the app's migration because a migrator-issued `GRANT USAGE ON SCHEMA public` is a no-op (the migrator holds CREATE, not ownership or grant option), so only the applier can actually grant it. The app's `db/migrations/0000_bootstrap_grants.sql` migration issues `ALTER DEFAULT PRIVILEGES` in that schema, which is what gives the runtime user DML on the tables its migrator creates, plus one global default-privileges revoke (no schema clause, by design) that strips PUBLIC's EXECUTE on every routine the migrator ever creates. Runtime and migrator account IDs are operationally fixed. Renaming the runtime account strands its table and sequence ACLs and future default grants. Renaming the migrator strands object ownership and its `pg_default_acl` records. Account rotation is deferred until Cloud SQL's required memberships and administrator path have been live-tested. A Cloud Run Job applies the migrations, driven from the website app's deploy pipeline. Connection details for the runtime user and the migrator are in the outputs. The database resources lean on `sqladmin.googleapis.com`, enabled project-wide by `platform`. This stack declares only the `compute` and `dns` APIs it consumes directly, the same borrowing `apis` records.

## Event export

`event_export.tf` builds the exporter that copies the website database's `event` table into the BigQuery dataset `website_export` (EU multi-region) every hour, as dfo-website's `node dist/export-events.cjs`. Visitor and user ids leave Postgres only as HMAC-SHA256 under `EXPORT_ID_HMAC_KEY`, and no free text leaves at all. The job creates its own `event` table; Terraform owns the dataset and its grants only.

Every tier gets the exporter's identity and database access, because dfo-website's migration that runs `GRANT SELECT ON "event" TO website_export_reader` runs in every tier. The identity is the service account `dfo-dev-website-stg-export` (`dfo-prod-website-export` in prod), its IAM database user, and the same `roles/cloudsql.client` and login-only pair the runtime user holds. Two provision scripts create the NOLOGIN role `website_export_reader` if it is absent, grant it CONNECT on the website database and USAGE on its public schema, and make the exporter user a member. Every privilege sits on the role, so the exporter can read exactly what dfo-website's migrations grant that role. Postgres roles are instance-wide, and each instance hosts one website database, so one role name serves every tier.

Only `infra/dfo-prod/website/env.auto.tfvars` sets `event_export_enabled = true`. In prod it adds:

- the `website_export` dataset, with `WRITER` for the exporter through `google_bigquery_dataset_access` and no `access` blocks, which would drop the grants such resources add here and in the telemetry stack;
- `roles/bigquery.jobUser` on the project for the exporter;
- the secret `dfo-prod-website-export-hmac-key`, generated like the auth secret and mounted pinned to its version;
- the website service mounting the same secret as `EXPORT_ID_HMAC_KEY`, pinned to the same version, which the app uses to HMAC the signed-in user id into the `x-dfo-account` header it sends the Studio harness;
- the Job `dfo-prod-website-export`, on the service's PSC network with the service's `WEBSITE_DB_*` settings and the exporter as `WEBSITE_DB_USER`, plus `EXPORT_BQ_PROJECT`, `EXPORT_BQ_DATASET`, `EXPORT_BQ_LOCATION` (the dataset's location) and `EXPORT_ID_HMAC_KEY`;
- an hourly Cloud Scheduler trigger whose own service account holds `roles/run.invoker` on the Job alone;
- `roles/run.developer` on the Job and `roles/iam.serviceAccountUser` on the exporter for the website deployer.

The Job bootstraps from `gcr.io/cloudrun/hello`, which has no `node`, so an execution before dfo-website's deploy moves the image fails. The deploy finds the Job through `EXPORT_JOB_WEBSITE`, which `scripts/handoff.sh dfo-prod website` writes from the `export_job_name` output. Executions have a 30-minute timeout and no retry, since the next hourly run replaces the same days.

Rotating the hashing key means bumping `website_export_hmac_key_version`. The Job and the website service take the new version in the same apply, so every exported user hash and every Studio account digest change together. Only the days the next run reloads carry the new hashes, so a rotation also needs the `event` table dropped for a full reload.

## Internal engineering accounts

`INTERNAL_ENG_EMAILS` is the comma-separated list of email addresses and bare domains (`example.org`) whose signed-in users' events the app records with `internal_eng: true`, so analytics can leave engineering use out of usage metrics. Each entry is matched exactly and case-insensitively against a verified email only (`src/lib/events/internalEng.ts` in dfo-website). Unset or empty, the app marks nobody. The list names staff and this repository is public, so it lives in Secret Manager: `internal_eng_emails.tf` owns the secret container (`dfo-dev-website-staging-internal-eng-emails`) and the mount, and the list itself is added out-of-band as a version. The `cloud-run-service` module grants the website's runtime service account `roles/secretmanager.secretAccessor` on it, as it does for every secret in `secret_env_vars`.

The mount tracks `latest`, so a change to the list is a new version plus a new revision, with no Terraform change. A placeholder first version holding the literal `none` keeps the mount resolvable, since Cloud Run refuses to start a revision whose secret env var can't be read. The app reads an entry without `@` as a domain and matches it exactly against a verified email's domain. `none` is a single-label name with no public mail domain, so the placeholder marks nobody. After the first apply, add the list as a new version holding every entry, since each version replaces the whole list. The entries below are placeholders:

```
printf '%s' 'eng@example.org,example.net' | gcloud secrets versions add dfo-dev-website-staging-internal-eng-emails \
  --project dev-fin-observatory --data-file=-
```

`printf` rather than `echo` keeps a trailing newline out of the stored value. A secret env var resolves when an instance starts, so running instances keep the list they started with until the service rolls onto a new revision. Force one without a new image with the label roll in "Rolling onto a new revision".

The app sets the flag when it records an event, so a list change reaches new events only, and events recorded earlier keep their flag. The anonymous events (`share.open`, `embed.view`, `feedback.submit`) carry only the email's domain, so on them only a domain entry sets the flag.

## Share migration

`share_migrate_job.tf` builds the Job `dfo-dev-website-staging-share-migrate`, which runs dfo-website's `node dist/migrate-shares.cjs` once to move the website's `share` rows into dfo-apis's Presentation store. For each owned share it mints or reuses the owner's write token in `share_token` and calls dfo-apis's share import route with the token's SHA-256. Guest shares go with no digest. A share it cannot import prints `share <id>: <code> <detail>` and the run carries on, then exits 1. A re-run reuses stored tokens and dfo-apis answers an imported share as unchanged, so running it again after a fix is safe.

The Job runs as the service's runtime account with the service's `WEBSITE_DB_*` settings, since it writes `share_token` with the same DML the service holds. It reads the apis base URL from `SEARCH_API_BASE` and calls dfo-apis with an ID token minted as that account, which `website_apis_invoker` already allows. `PRESENTATION_SHARE_IMPORT_PRINCIPAL` reads `latest` of the `apis` stack's `dfo-dev-share-import-principal` through `var.share_import_principal_secret_id`, and the runtime account holds `roles/secretmanager.secretAccessor` on that secret alone. The Job uses the service's PSC network, a one-hour timeout and no retry. The deployer holds `roles/run.developer` on it.

The Job bootstraps from `gcr.io/cloudrun/hello`, which has no `node`, so an execution before dfo-website's deploy moves the image fails. The deploy finds the Job through `SHARE_MIGRATE_JOB_WEBSITE`, which `scripts/handoff.sh dfo-dev website` writes from the `share_migrate_job_name` output. Once dfo-apis serves the import route and the deploy has moved the image, run:

```bash
gcloud run jobs execute dfo-dev-website-staging-share-migrate \
  --region=northamerica-northeast1 --project=dev-fin-observatory --wait
```

On exit 1, read the `share <id>:` lines in the execution's logs, fix the cause, and run it again. Then run `normalise-recipes` on `dfo-dev-datasets-maintenance` (see the `apis` stack's README). The Job, the import route and its principal are removed once prod's shares are migrated.

## Library share check

`library_share_check.tf` builds the Job `dfo-dev-website-staging-library-share-check`, which runs dfo-website's `node dist/check-library-shares.cjs` every day at 06:00 UTC from the Cloud Scheduler job `dfo-dev-website-staging-library-share-check-tick`. It lists the published rows of `library_artifact` and reads each one's share, slot cards and slot rows from dfo-apis as the Library page does. Each failed read logs one JSON line with `event` `library_share_check_failed`, and the run exits 1 when any artifact fails or the run cannot run. dfo-website's `docs/development.md` ("Library share check") lists the failure classes. It uses the website’s `V2_COMPONENTS_ENABLED` and `V2_VERSIONS_ENABLED` settings and its `LIVE_REFRESH_PRINCIPAL` mount, so its share reads switch with the service.

The Job runs as the service's runtime account with the service's `WEBSITE_DB_*` settings and `SEARCH_API_BASE`, and calls dfo-apis with an ID token minted as that account, which `website_apis_invoker` already allows. It uses the service's PSC network, 1 GiB of memory, a 3600-second timeout and no retry, since the check rereads a transient failure itself. The deployer holds `roles/run.developer` on it, and the Scheduler calls the Cloud Run Admin API as `dfo-dev-website-stg-libchk-sch`, which holds `roles/run.invoker` on this Job alone. The Job exists in both environments, since Library admins publish while `library_enabled` is false.

The Job also runs the website's part of an identity snapshot, once a website release that has the collector has moved its image. The Job's command is already `node`, so an execution's `--args` start with `dist/collect-identity-references.cjs`. A failed collector run counts as a failed share check and opens the alert "Library share check failed", which notifies no one here. A completed one holds the alert "Library share check not running" off for up to 26 hours, even while the daily check is paused. `reference_parts.tf` lets the runtime account create objects under `website-identity-references/` in `dev-fin-observatory-datasets-working`. It cannot read, list, overwrite or delete them, and the bucket deletes each part after 30 days. dfo-apis' `deploy/README.md` gives the command.

The log-based metric `dfo-dev-website-staging-library-share-check-failed` counts the failure lines. The alert policy "Library share check failed on dfo-dev-website-staging" opens on any failure line, and on any failed execution, which catches a run that dies before it logs. The policy "Library share check not running on dfo-dev-website-staging" opens when 26 hours pass with no completed execution of the Job, whatever its result, such as when the Scheduler is paused. It counts Cloud Run's `job/completed_execution_count`, because Cloud Monitoring refuses a PromQL lookback past 1d1h on a log-based metric. It also opens within minutes of its creation and closes after the first completed run. Both policies notify the channel named by `alert_notification_channel`. That is null here, so in dfo-dev the incidents show in Cloud Monitoring and notify no one.

The Job bootstraps from `gcr.io/cloudrun/hello`, which has no `node`, so an execution before dfo-website's deploy moves the image fails and opens the alert. The deploy finds the Job through `LIBRARY_SHARE_CHECK_JOB_WEBSITE`, which `scripts/handoff.sh dfo-dev website` writes from the `library_share_check_job_name` output. To run the check by hand:

```bash
gcloud run jobs execute dfo-dev-website-staging-library-share-check \
  --region=northamerica-northeast1 --project=dev-fin-observatory --wait
```

## Conversation erasure

`conversation_erase.tf` builds the Job `dfo-dev-website-staging-conversation-erase`, which runs dfo-website's `node dist/erase-conversations.cjs` every day at 06:30 UTC. It has the harness erase its copy of each deleted Studio conversation (dfo-website `docs/development.md`, "Conversation erasure"). It runs as the service's runtime account with the service's `WEBSITE_DB_*` settings, `STUDIO_API_BASE` and `STUDIO_TOKEN`.

`conversation_erase_enabled` is false by default, which pauses the daily trigger and disables the alert. Set it to true once the website image with the job and the harness with `POST /api/studio/erase` are live, and start the Job once by hand, since the alert is open until the first successful run.

`conversation_erase_apply` is false by default, and the run then only counts what is due. Setting it to true is permanent, and the first two runs erase every conversation deleted so far. Read the counts first, in the `conversation_erase_summary` line of the last run.

After the apply, run `scripts/handoff.sh dfo-dev website`, which writes `CONVERSATION_ERASE_JOB_WEBSITE`. The website's deploy fails its configuration check without it. The alert "Conversation erasure not succeeding" opens after 26 hours with no successful run.

## Docs corpus bucket

`docs_corpus.tf` builds the bucket `dfo-dev-docs-corpus-dev-fin-observatory`, which holds the docs corpus: an immutable copy of each corpus version under `versions/<version>/`, and `current.json` at the root, a small pointer to the live version that the website polls. The bucket has uniform bucket-level access and enforced public access prevention. The bucket has no lifecycle rule, since an age rule would delete the live version after 90 days without a publish; the publisher prunes old versions only once a version is marked good, and then keeps the live, previous and marked ones. The service gets the bucket name as `DOCS_BUCKET`.

The service account `dfo-dev-docs-publisher` holds `roles/storage.objectUser` on this bucket alone and no project role. Impersonating it through Workload Identity Federation needs a GitHub Actions job in `DevelopmentFinanceObservatory/docs` that runs on `refs/heads/dev` and declares the GitHub Environment `corpus-staging`. `docs_publish_branch` and `docs_publish_environment` set both from `var.tier`. The bucket keeps the default seven-day soft delete, so an object the publisher prunes by mistake can be restored. The website's runtime account holds `roles/storage.objectViewer`. `dfo_docs_repository_id` is copied from `foundation`'s `github_repositories["docs"].id`, because the pool admits only listed ids. The publisher's email is the `docs_publisher_service_account` output and the bucket name is `docs_corpus_bucket_name`. No webhook or secret is involved.

Production serves a corpus version only after staging has published it. The promote job of dfo-docs (`dfo-docs-publish promote --from <staging bucket> --bucket <prod bucket>`, in the GitHub Environment `corpus-production`) runs as `dfo-prod-docs-publisher` and copies the version out of this bucket. That account holds `roles/storage.objectViewer` on this bucket alone, the `docs_corpus_promoter` grant, so it can list and read objects and write none. Its email reaches this stack as `docs_corpus_promoter_service_account` in `env.auto.tfvars`, copied from the dfo-prod website stack's `docs_publisher_service_account` output, so a plan here never reads dfo-prod's state. The variable is null by default and the stack refuses it on the production tier. IAM refuses a binding for an account that does not exist, so `env.auto.tfvars` keeps it null until the dfo-prod website stack is applied, and a separate change then sets it. Until then the promote job cannot read this bucket.

### Seeding the staging corpus

The website needs a corpus in this bucket before a revision that reads `DOCS_BUCKET` takes traffic: with an empty bucket it starts and `/docs` fails. The docs repository's publish job runs only from its `dev` branch, so the first version is published by hand, by an operator whose own credentials can write objects in the bucket, from a checkout of the docs branch that adds the publisher:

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
