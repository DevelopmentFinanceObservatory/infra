variable "project_id" {
  description = "GCP project this environment deploys into."
  type        = string
}

variable "region" {
  description = "Default GCP region for regional resources."
  type        = string
}

variable "namespace" {
  description = "Prefix for this environment's resource names, such as dfo-dev."
  type        = string
}

variable "tier" {
  description = "Deployment tier this environment's website serves: staging in dfo-dev, production in dfo-prod. Staging resource names end in -staging; production names carry no tier."
  type        = string

  validation {
    condition     = contains(["staging", "production"], var.tier)
    error_message = "tier must be staging or production."
  }
}

variable "deployer_service_account" {
  description = "Email of dfo-website's CI image-deployer service account, which the foundation stack creates. Copied from that stack's output as a plain value; the data lookup in main.tf still fails the plan if the account does not exist."
  type        = string
}

variable "cloudsql_login_role_id" {
  description = "Id of this stack's project-scoped custom role for Cloud SQL IAM login without the Data API, such as dfoDevWebsiteCloudsqlLoginOnly. See database.tf."
  type        = string
}

variable "platform_psc_service_attachment_uri" {
  description = "Target URI of the shared Cloud SQL instance's PSC service attachment, copied from the platform stack's psc_service_attachment_uri output rather than read through remote state, so this stack's plan never depends on that stack having applied."
  type        = string
}

variable "platform_dns_name" {
  description = "The shared Cloud SQL instance's PSC DNS name, copied from the platform stack's dns_name output rather than read through remote state, so this stack's plan never depends on that stack having applied."
  type        = string
}

variable "platform_postgres_instance_name" {
  description = "Name of the shared Cloud SQL instance from the platform stack, copied from that stack's instance_name output rather than read through remote state, so this stack's plan never depends on that stack having applied."
  type        = string
}

variable "platform_postgres_connection_name" {
  description = "Cloud SQL connection name (project:region:instance) of the shared instance from the platform stack, the value the Cloud SQL connector resolves an instance from, copied from that stack's connection_name output rather than read through remote state, so this stack's plan never depends on that stack having applied."
  type        = string
}

variable "studio_api_base" {
  description = "Base URL of the ai stack's Cloud Run service, which the website's /api/studio/* proxy forwards requests to. Copied from the `ai` stack's `service_url` output rather than read through remote state, so this stack's plan never depends on that stack having applied."
  type        = string
}

variable "search_api_base" {
  description = "Base URL of the apis stack's Cloud Run service, which the website's search, datasets and graph proxies forward to. A bare host with no path suffix. Copied from the `apis` stack's `service_url` output rather than read through remote state, so this stack's plan never depends on that stack having applied. The service refuses to start without it."
  type        = string
}

variable "apis_service_name" {
  description = "Name of the apis stack's Cloud Run service, in this stack's project and region, on which this stack grants the website's runtime service account roles/run.invoker. Copied from the `apis` stack's `service_name` output. The apis stack applies before this one, so the service exists when this grant applies."
  type        = string
}

variable "website_url" {
  description = "The website service's own public URL. A module self-reference to module.website_service.service_url would cycle, since the module can't consume its own not-yet-created service's URL as one of its inputs, so this value is copied in as a literal instead."
  type        = string
}

variable "ingress" {
  description = "Which sources may reach the website's Cloud Run URL, passed to the cloud-run-service module's `ingress`. INGRESS_TRAFFIC_ALL accepts the internet. INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER accepts only the global external Application Load Balancer in front of the site, so requests to the run.app URL are refused."
  type        = string
  default     = "INGRESS_TRAFFIC_ALL"
}

variable "trusted_proxy_hops" {
  description = "How many proxies the website trusts to append to X-Forwarded-For, counted from the right, so the entry at that depth is the client address. Null omits the TRUSTED_PROXY_HOPS env var and the app uses its default of 0, the rightmost entry, which is what Google's front end appends on a bare run.app URL. Behind Cloudflare and the Google load balancer the header reads \"client, cloudflare-edge, lb\", so the client sits 2 hops from the right."
  type        = number
  default     = null

  validation {
    condition     = var.trusted_proxy_hops == null ? true : (var.trusted_proxy_hops >= 0 && floor(var.trusted_proxy_hops) == var.trusted_proxy_hops)
    error_message = "trusted_proxy_hops must be null or a whole number of at least 0."
  }
}

variable "graph_explorer_placeholder_email_domains" {
  description = "Email domains the first version of the Graph Explorer secret holds at its first apply, so the service admits them before the full list is added out-of-band. Keep to domains that may appear in this public repository. See graph_explorer_domains.tf."
  type        = list(string)

  validation {
    condition     = length(var.graph_explorer_placeholder_email_domains) > 0
    error_message = "graph_explorer_placeholder_email_domains must name at least one domain, since a secret version cannot be empty."
  }

  validation {
    condition     = alltrue([for domain in var.graph_explorer_placeholder_email_domains : can(regex("^[a-z0-9-]+(\\.[a-z0-9-]+)+$", domain))])
    error_message = "graph_explorer_placeholder_email_domains must hold lower-case domains such as one.org, with no @ and no spaces."
  }
}

variable "library_enabled" {
  description = "Whether the website's Library (/library) is public, set as LIBRARY_ENABLED. While false, Library admins (ADMIN_EMAILS) can still publish to it and open its pages, and everyone else gets a 404 there, with no Library links and no Library URLs in the sitemap."
  type        = bool
  default     = false
}

variable "studio_routing_enabled" {
  description = "Whether Get Data asks the search API's Studio router to move questions that need analysis into Studio, set as STUDIO_ROUTING_ENABLED. The search API refuses the opt-in field until it serves it, so set this true only where that API is live, and false before rolling the API back past it."
  type        = bool
  default     = false
}

variable "studio_prompt_enabled" {
  description = "Whether Studio pages draw the Prompt layout, set as STUDIO_PROMPT_ENABLED. While true, `/studio?studio=classic` gives a visitor the classic chat layout for the browser session. While false every visitor gets the classic layout. The Prompt layout sends `hold_removals` and other fields that the Studio harness refuses with 422 until it serves them, so set this true only where that harness is live."
  type        = bool
  default     = false
}

variable "datasets_pin_principal_secret_id" {
  description = "Secret Manager id of the datasets pin principal secret. Copied from the `apis` stack's `google_secret_manager_secret.datasets_pin_principal.secret_id`. A plain value keeps this stack's plan independent of whether the `apis` stack has created the secret yet, which a `data \"google_secret_manager_secret\"` lookup would not. See README."
  type        = string
}

variable "live_refresh_principal_secret_id" {
  description = "Secret Manager id of the live-refresh principal secret. Copied from the `apis` stack's `google_secret_manager_secret.live_refresh_principal.secret_id`. A plain value keeps this stack's plan independent of whether the `apis` stack has created the secret yet, which a `data \"google_secret_manager_secret\"` lookup would not. See README."
  type        = string
}

variable "caller_hmac_key_secret_id" {
  description = "Secret Manager id of the caller HMAC key secret. Copied from the `apis` stack's `google_secret_manager_secret.caller_hmac_key.secret_id`. A plain value keeps this stack's plan independent of whether the `apis` stack has created the secret yet, which a `data \"google_secret_manager_secret\"` lookup would not. See README."
  type        = string
}

variable "caller_principal_secret_id" {
  description = "Secret Manager id of the caller principal secret. Copied from the `apis` stack's `google_secret_manager_secret.caller_principal.secret_id`. A plain value keeps this stack's plan independent of whether the `apis` stack has created the secret yet, which a `data \"google_secret_manager_secret\"` lookup would not. See README."
  type        = string
}

variable "share_import_principal_secret_id" {
  description = "Secret Manager id of the share import principal secret, which the share migration Job sends to dfo-apis. Copied from the `apis` stack's `google_secret_manager_secret.share_import_principal.secret_id`. A plain value keeps this stack's plan independent of whether the `apis` stack has created the secret yet, which a `data \"google_secret_manager_secret\"` lookup would not. See README."
  type        = string
}

variable "posthog_key" {
  description = "PostHog project API key (public write-only token, see README \"PostHog telemetry\") for the DFO project on PostHog Cloud EU, org-managed in the PostHog UI rather than by Terraform."
  type        = string
}

variable "posthog_host" {
  description = "PostHog ingestion endpoint. The project lives on PostHog Cloud EU, so this is the EU ingest host."
  type        = string
  default     = "https://eu.i.posthog.com"
}

variable "stateless_deletion_protection" {
  description = "Deletion protection for this stack's Cloud Run services and Jobs, the same flag the dcp stack passes to its Cloud Run resources. They hold no data of their own, so this guards against an accidental destroy or replace rather than data loss. Off in dfo-dev, so `terraform destroy` and replaces stay unblocked; on in dfo-prod."
  type        = bool
}

variable "min_instances" {
  description = "Instances Cloud Run keeps warm for the website service. 0 lets it scale to zero, and the first request after an idle spell waits for a Next.js cold start. With cpu_idle, a warm instance bills at the idle rate between requests."
  type        = number
  default     = 0
}

variable "ses" {
  description = "The IAM role in ONE's SES account that this service assumes with its Google identity to send sign-in email through the Amazon SES API: the role's ARN, the account's region, and the ID token audience the role's trust policy requires. Null omits SES_ROLE_ARN, SES_REGION and SES_TOKEN_AUDIENCE, and the app offers no email sign-in. See README, \"Email sign-in\"."
  type = object({
    role_arn       = string
    region         = string
    token_audience = string
  })
  default = null

  validation {
    condition = var.ses == null ? true : (
      can(regex("^arn:aws:iam::[0-9]{12}:role/.+$", var.ses.role_arn)) &&
      can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]$", var.ses.region)) &&
      can(regex("\\S", var.ses.token_audience))
    )
    error_message = "ses must be null or set role_arn to an IAM role ARN such as arn:aws:iam::123456789012:role/name, region to an AWS region such as us-east-1, and token_audience to a non-blank string."
  }
}

variable "website_v2" {
  description = "Independent v2 website switches. Set each after its upstream routes, token and account prerequisites are ready."
  type = object({
    versions_enabled                  = optional(bool, false)
    graph_enabled                     = optional(bool, false)
    visitor_tokens_enabled            = optional(bool, false)
    component_accounts_enabled        = optional(bool, false)
    download_citations_enabled        = optional(bool, false)
    components_enabled                = optional(bool, false)
    component_share_writes_enabled    = optional(bool, false)
    component_share_redirects_enabled = optional(bool, false)
    search_enabled                    = optional(bool, false)
    studio_seed_enabled               = optional(bool, false)
  })
  default  = {}
  nullable = false

  validation {
    condition     = !var.website_v2.visitor_tokens_enabled || var.token_signing_key_version != null
    error_message = "Visitor tokens require a pinned website signing key version."
  }

  # A visitor token lets an account create components, which only the
  # component account calls remove when the account is deleted.
  validation {
    condition     = !var.website_v2.visitor_tokens_enabled || var.website_v2.component_accounts_enabled
    error_message = "Visitor tokens require component accounts, so that deleting an account removes its components."
  }
}

variable "guest_issue_daily_max" {
  description = "Number of guest subjects the website may issue each UTC day per address."
  type        = number
  default     = 5
  nullable    = false

  validation {
    condition = (
      var.guest_issue_daily_max >= 1 && var.guest_issue_daily_max <= 9007199254740991 &&
      floor(var.guest_issue_daily_max) == var.guest_issue_daily_max
    )
    error_message = "Guest issuance requires a positive JavaScript safe integer."
  }
}

variable "studio_guest_prompts" {
  description = "Studio prompts a signed-out visitor may send each UTC day, per network address."
  type        = number
  default     = 5
  nullable    = false

  validation {
    condition     = var.studio_guest_prompts >= 1 && floor(var.studio_guest_prompts) == var.studio_guest_prompts
    error_message = "studio_guest_prompts must be a whole number of at least 1."
  }
}

variable "v1_route_notices" {
  description = "Legacy group notices with a UTC deprecation date and optional sunset. An empty map sends no notices."
  type = map(object({
    deprecated_at = string
    sunset_at     = optional(string)
  }))
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      for group, notice in var.v1_route_notices :
      contains(local.v1_route_groups, group) &&
      can(regex(local.v1_route_timestamp, notice.deprecated_at)) &&
      can(timecmp(notice.deprecated_at, notice.deprecated_at)) &&
      (notice.sunset_at == null ? true : (
        can(regex(local.v1_route_timestamp, notice.sunset_at)) &&
        try(timecmp(notice.sunset_at, notice.deprecated_at) >= 0, false)
      ))
    ])
    error_message = "Use known legacy groups and UTC YYYY-MM-DDTHH:MM:SSZ dates with sunset at or after deprecation."
  }
}

variable "v1_route_retirements" {
  description = "Legacy route groups cleared for retirement after their notices and destination checks. Empty keeps every existing route."
  type        = set(string)
  default     = []
  nullable    = false

  validation {
    condition     = length(setsubtract(var.v1_route_retirements, local.v1_route_groups)) == 0
    error_message = "Use only known legacy route groups for retirement."
  }
}

variable "turnstile_site_key" {
  description = "Site key of the Cloudflare Turnstile widget on the login page. The login page renders it, so it is public and passed as a plain env var. Null omits TURNSTILE_SITE_KEY, and the app offers no email sign-in. See README, \"Email sign-in\"."
  type        = string
  default     = null
}

variable "api_key_tag_secrets_version" {
  description = "Version of the API key tag secret that the service mounts as API_KEY_TAG_SECRETS. Pinned, so a new version reaches instances only through the revision an apply of this value creates. 1 is the version api_key_tag_secrets.tf generates. A rotation adds versions by hand and sets this to each in turn. See README, \"API key tag secrets\"."
  type        = string

  validation {
    condition     = can(regex("^[1-9][0-9]*$", var.api_key_tag_secrets_version))
    error_message = "api_key_tag_secrets_version must be a version number such as \"1\"; \"latest\" would let a new version reach instances before any revision."
  }
}

variable "admin_emails_version" {
  description = "Version of the admin emails secret that the service mounts as ADMIN_EMAILS. Pinned, so a new list reaches instances only through the revision an apply of this value creates, after its pull request is reviewed. 1 is the `none` placeholder admin_emails.tf creates, which admits nobody. See README, \"Admin emails\"."
  type        = string

  validation {
    condition     = can(regex("^[1-9][0-9]*$", var.admin_emails_version))
    error_message = "admin_emails_version must be a version number such as \"1\"; \"latest\" would let anyone who can add a version grant admin without review."
  }
}

variable "alert_notification_channel" {
  description = "Display name of an existing Cloud Monitoring notification channel in this project that every alert policy in the stack notifies. Plan fails unless exactly one channel has that name. Null leaves the policies with no channel."
  type        = string
  default     = null
}

variable "sign_in_providers" {
  description = "Social sign-in providers the service mounts, each as a <website name>-<provider>-client-id and -client-secret pair that the owner registers by hand (sign_in_providers.tf). The plan fails while a listed provider's secrets are missing. Empty mounts none, and /login offers no social sign-in."
  type        = list(string)
  default     = ["google", "github", "microsoft"]
  nullable    = false

  validation {
    condition     = length(setsubtract(var.sign_in_providers, ["google", "github", "microsoft"])) == 0 && length(distinct(var.sign_in_providers)) == length(var.sign_in_providers)
    error_message = "sign_in_providers must list distinct providers from google, github and microsoft."
  }
}
