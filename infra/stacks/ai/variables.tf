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

# Each Gemini caller reads its own key through its own secret. Prod's keys sit
# in one AI Studio project, gen-lang-client-0530528735, and dev's in
# dev-fin-observatory, so Monitoring's request counts by credential split
# spend by caller. The billing export splits it only by project.
variable "gemini_api_key_secret_id" {
  description = "Secret Manager id of the Gemini API key the ai service mounts as GOOGLE_API_KEY, which serves the harness and its direct genai calls, such as dfo-prod-ai-gemini-api-key. The secret is created outside Terraform and must hold a version before apply."
  type        = string
}

variable "gemini_api_key_retained_secret_ids" {
  description = "Secret Manager ids of Gemini key secrets a previous revision of the ai service still mounts. The runtime SA keeps secretAccessor on each, so that revision can start instances and take rollback traffic. Empty the list once the rollback window passes."
  type        = list(string)
  default     = []
}

variable "cloudsql_login_role_id" {
  description = "Id of this stack's project-scoped custom role for Cloud SQL IAM login without the Data API, such as dfoDevAiCloudsqlLoginOnly. See session_store.tf."
  type        = string
}

# The values below reach this stack as plain values in each environment's
# env.auto.tfvars rather than through `terraform_remote_state`. A plain
# value copied from the owning stack's output keeps this stack's plan from
# ever depending on that stack having applied, the same rationale the `apis`
# stack records for its own copies.

variable "dfo_apis_url" {
  description = "Base URL of the apis stack's Cloud Run service, which serves both the Search and Datasets APIs behind /api/search and /api/datasets. Copied from the `apis` stack's `service_url` output. A bare host with no path suffix — data-mcp holds the two path prefixes and appends them itself."
  type        = string
}

variable "apis_service_name" {
  description = "Name of the apis stack's Cloud Run service, in this stack's project and region, on which this stack grants the ai runtime service account roles/run.invoker. Copied from the `apis` stack's `service_name` output. The apis stack applies before this one, so the service exists when this grant applies."
  type        = string
}

variable "datasets_first_party_principal_secret_id" {
  description = "Secret Manager id of the shared datasets first-party principal secret. Copied from the `apis` stack's `google_secret_manager_secret.datasets_first_party_principal.secret_id` output as a plain value rather than through a `data` source: a `data \"google_secret_manager_secret\"` lookup resolves against live state at plan time, which this stack's plan must not depend on since the `apis` stack creates the secret in this same change."
  type        = string
}

variable "live_refresh_principal_secret_id" {
  description = "Secret Manager id of the live-refresh principal secret. Copied from the `apis` stack's `google_secret_manager_secret.live_refresh_principal.secret_id`. A plain value keeps this stack's plan independent of whether the `apis` stack has created the secret yet, which a `data \"google_secret_manager_secret\"` lookup would not."
  type        = string
}

variable "caller_principal_secret_id" {
  description = "Secret Manager id of the caller principal secret. Copied from the `apis` stack's `google_secret_manager_secret.caller_principal.secret_id`. A plain value keeps this stack's plan independent of whether the `apis` stack has created the secret yet, which a `data \"google_secret_manager_secret\"` lookup would not."
  type        = string
}

variable "presentation_public_url" {
  description = "Public URL prefix under which presentation-mcp is reachable from a browser. It is the website's /mcp/presentation route, which forwards to this service's per-server mount. The app views resolve their theme stylesheet against it. Copied from the `website` stack's `website_url` value plus the path, a plain value so this plan never depends on that stack having applied. The service fails to start without it."
  type        = string
}

variable "site_origin" {
  description = "Public origin of the website, with no path, such as https://developmentfinance.org. data-mcp builds the artifact links it hands to models from it, and the website proxies those links to the apis service. Copied from the `website` stack's `website_url` value, a plain value so this plan never depends on that stack having applied. The service fails to start without it."
  type        = string

  validation {
    condition     = can(regex("^https://[^/]+$", var.site_origin))
    error_message = "site_origin must start with https:// and carry no path or trailing slash."
  }
}

variable "platform_postgres_instance_name" {
  description = "Name of the shared Cloud SQL instance from the `platform` stack. Copied from that stack's `instance_name` output."
  type        = string
}

variable "platform_postgres_connection_name" {
  description = "Connection name (project:region:instance) of the shared Cloud SQL instance from the `platform` stack, the value the Cloud SQL connector resolves an instance from. Copied from that stack's `connection_name` output."
  type        = string
}

variable "stateless_deletion_protection" {
  description = "Deletion protection for this stack's Cloud Run services and Jobs, the same flag the dcp stack passes to its Cloud Run resources. They hold no data of their own, so this guards against an accidental destroy or replace rather than data loss. Off in dfo-dev, so `terraform destroy` and replaces stay unblocked; on in dfo-prod."
  type        = bool
}

variable "external_mint_concurrency" {
  description = "Fresh get_data builds one harness process holds for outside callers (EXTERNAL_MINT_CONCURRENCY). The service runs at most two instances, so outside callers hold at most twice this many builds across the platform. dfo-apis admits two outside builds per instance (a 960 MiB outside share of its ledger over a 480 MiB build charge) and refuses the rest with a retryable 503. Null leaves the variable unset, so data-mcp uses its default of 1."
  type        = number
  default     = null

  validation {
    condition     = var.external_mint_concurrency == null ? true : (var.external_mint_concurrency >= 1 && var.external_mint_concurrency == floor(var.external_mint_concurrency))
    error_message = "external_mint_concurrency must be null or a whole number of at least 1."
  }
}

variable "studio_tool_transport" {
  description = "How Studio's planner, compiler and execute node reach data-mcp and analysis-mcp (STUDIO_TOOL_TRANSPORT): \"in_process\" calls the tools inside the harness process, \"loopback\" calls them over HTTP on the in-container mounts. The harness refuses in_process unless DATA_MCP_URL and ANALYSIS_MCP_URL name its own loopback mounts, which holds while this stack leaves both unset. Null leaves the variable unset, so the harness uses loopback."
  type        = string
  default     = null

  validation {
    condition     = var.studio_tool_transport == null ? true : contains(["in_process", "loopback"], var.studio_tool_transport)
    error_message = "studio_tool_transport must be null, \"in_process\" or \"loopback\"."
  }
}

variable "harness_v2" {
  description = "Which dfo-apis v2 operations the harness uses. graph_enabled reads graph nodes and names through /internal/graph, presentation_enabled reads the Presentation catalogue from /internal/presentation, and components_enabled stores charts as v2 components. Each needs the matching DFO_V2_MOUNT_* setting on the API first, and the live-refresh principal or, under account authority, the ai runtime account in the API's refresh grant."
  type = object({
    graph_enabled        = optional(bool, false)
    presentation_enabled = optional(bool, false)
    components_enabled   = optional(bool, false)
  })
  default  = {}
  nullable = false
}

variable "jev_key_enabled" {
  description = "Mounts TypeSafe's API key (the <namespace>-ai-typesafe-api-key secret, created by hand) as DFO_JEV_API_KEY. With it the harness outlines the card a Studio question is likely to draw, titles Studio sessions and ranks the public MCP's Next: lines. False does not read the secret, and the harness does none of the three."
  type        = bool
  default     = true
  nullable    = false
}

variable "jev_secret" {
  description = "The project and id of a secret in another project to mount as DFO_JEV_API_KEY, in place of <namespace>-ai-typesafe-api-key. The apply grants the runtime service account secretAccessor on it, so whoever applies must be able to set IAM on that secret. Null mounts this project's own."
  type = object({
    project   = string
    secret_id = string
  })
  default = null
}

variable "langfuse_tracing_enabled" {
  description = "Mounts the Langfuse key pair (the <namespace>-langfuse-public-key and -secret-key secrets, created by hand) and the Langfuse settings on the service, so the harness exports traces. False reads neither secret and the harness exports nothing. The export Job (langfuse_export.tf) reads the same secrets, so it needs this on."
  type        = bool
  default     = true
  nullable    = false

  validation {
    condition     = var.langfuse_tracing_enabled || !var.langfuse_export_enabled
    error_message = "langfuse_export_enabled needs langfuse_tracing_enabled, since the export Job reads the same Langfuse keys."
  }
}
