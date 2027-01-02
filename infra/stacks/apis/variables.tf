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

variable "alert_notification_channel" {
  description = "Display name of an existing Cloud Monitoring notification channel in this project that every alert policy in the stack notifies. Plan fails unless exactly one channel has that name. Null leaves the policies with no channel."
  type        = string
  default     = null
}

# Each Gemini caller reads its own key through its own secret. Prod's keys sit
# in one AI Studio project, gen-lang-client-0530528735, and dev's in
# dev-fin-observatory, so Monitoring's request counts by credential split
# spend by caller. The billing export splits it only by project.
variable "gemini_api_key_secret_id" {
  description = "Secret Manager id of the Gemini API key the apis service mounts as GEMINI_API_KEY, such as dfo-prod-apis-gemini-api-key. The secret is created outside Terraform and must hold a version before apply."
  type        = string
}

variable "gemini_api_key_retained_secret_ids" {
  description = "Secret Manager ids of Gemini key secrets a previous revision of the apis service or the search catalogue Job still mounts. The service runtime SA and the search catalogue Job SA keep secretAccessor on each, so that revision can start instances and take rollback traffic. Empty the list once the rollback window passes."
  type        = list(string)
  default     = []
}

variable "cloudsql_login_role_id" {
  description = "Id of this stack's project-scoped custom role for Cloud SQL IAM login without the Data API, such as dfoDevApisCloudsqlLoginOnly. See datasets_access.tf."
  type        = string
}

# A bare host. The search client appends `/core/api/v2` itself, so a value
# carrying the API root fails every call. The two Datasets URLs below take the
# opposite shape.
variable "search_graph_base" {
  description = "Base URL of the Data Commons graph the search engine resolves natural-language requests against."
  type        = string
}

# A dated release. The `gemini-flash-lite-latest` alias floats, so Google can
# change the model behind a running revision with no image or revision to
# record it, and frozen evaluation baselines stop being reproducible.
variable "search_engine_model" {
  description = "Gemini model the search engine uses to resolve natural-language requests."
  type        = string
  default     = "gemini-3.5-flash-lite"
}

# "jev" asks TypeSafe's Jev model to bind on search_jev_traffic_pct of queries,
# with Gemini as its fallback, and "shadow" serves Gemini while sampling calls
# to Jev. Either mounts the ${namespace}-typesafe-api-key secret, which no
# stack manages, and the service refuses to start without it.
variable "search_binder" {
  description = "Binder the search engine elects each part's shape with: gemini, jev or shadow."
  type        = string
  default     = "gemini"

  validation {
    condition     = contains(["gemini", "jev", "shadow"], var.search_binder)
    error_message = "search_binder must be gemini, jev or shadow."
  }
}

# Picked by a hash of the normalised query, so a repeated query keeps its
# binder. Read only when search_binder is "jev".
variable "search_jev_traffic_pct" {
  description = "Percent of queries, 0 to 100, the jev binder sends to Jev; the rest go to Gemini."
  type        = number
  default     = 100

  validation {
    condition     = var.search_jev_traffic_pct >= 0 && var.search_jev_traffic_pct <= 100 && floor(var.search_jev_traffic_pct) == var.search_jev_traffic_pct
    error_message = "search_jev_traffic_pct must be a whole number from 0 to 100."
  }
}

# Comma-separated browser-origin allowlist for CORS, applied platform-wide
# across every surface this service mounts. Empty means no CORS headers
# are added at all, and a wildcard is never used. It is also the first-party
# list each /v2 route that takes a browser write checks a request's Origin
# against, refusing any other 403. The website's gateway forwards the
# browser's Origin, so a plan that mounts /v2 search or datasets for the
# website lists the website's origin: dfo-prod/apis/v2-on.tfvars and
# dfo-v2/apis/consumers.tfvars do, and scripts/apis-settings-parity.test.sh
# checks it. The default renders keep it empty.
variable "dfo_cors_origins" {
  description = "Comma-separated allowlist of browser origins permitted to call the API cross-origin, applied platform-wide across every mounted surface. Empty disables CORS headers entirely; never set to a wildcard."
  type        = string
  default     = ""
}

# What /v2 may spend on search models in one UTC day, for all callers together.
# dfo-apis keeps 40% of it for callers who are not signed in, of which a sixth
# may go in one clock hour (SpendSettings in its v2/limits/prices.py). One
# caller may use a tenth of its share, and an MCP service's address half. An
# address has half of the hour, its MCP calls included. Once
# a share or a caller's part is spent, new questions of its callers answer 429
# until the window ends. Version 1 search has no ceiling. The default is dfo-apis's own.
variable "model_spend_ceiling_usd" {
  description = "Most US dollars /v2 may spend on search models in one UTC day."
  type        = number
  default     = 10

  validation {
    condition     = var.model_spend_ceiling_usd >= 0
    error_message = "model_spend_ceiling_usd must be 0 or more. At 0, /v2 answers no new question."
  }
}

# Two variables for one value. The graph and SDMX endpoints are separate
# fields on the app's settings, so each can point at its own deployment.
variable "datasets_graph_base_url" {
  description = "Data Commons API root the Datasets API's graph client calls, down to and including `/core/api`. The client appends `/v2/node` straight onto it, so a bare host answers 405."
  type        = string
}

variable "datasets_sdmx_base_url" {
  description = "Data Commons API root the Datasets API's SDMX client calls, down to and including `/core/api`. The client appends `/sdmx/v3/...` straight onto it."
  type        = string
}

variable "dfo_datasets_surface" {
  description = "Mounts the Datasets API surface when truthy. `dfo_apis.app._datasets_surface_enabled` reads this as `DFO_DATASETS_SURFACE`, strips and lowercases it, and treats \"1\" or \"true\" as truthy. Anything else, including unset, leaves the surface unmounted. \"true\" is the documented idiom."
  type        = string
  default     = "true"
}

# The Graph API's DCP client, not the Datasets API's, but the same shape and
# the same dev graph, kept as its own variable per the house convention that
# each consumer gets its own variable even where the value coincides.
variable "graph_dcp_base_url" {
  description = "Data Commons API root the Graph API's DCP client calls, down to and including `/core/api`. `materialise.graph.LiveGraphReader` appends `/v2/node` and `/v2/observation` straight onto it, so a bare host fails every call."
  type        = string
}

variable "dfo_graph_surface" {
  description = "Mounts the Graph API surface when truthy. `dfo_apis.app._graph_surface_enabled` reads this as `DFO_GRAPH_SURFACE`, strips and lowercases it, and treats \"1\" or \"true\" as truthy. Anything else, including unset, leaves the surface unmounted. \"true\" is the documented idiom."
  type        = string
  default     = "true"
}

variable "dfo_skills_surface" {
  description = "Mounts the Skills API surface at `/api/skills` when truthy. `dfo_apis.app._SurfaceFlags` reads this as `DFO_SKILLS_SURFACE`, strips and lowercases it, and treats \"1\" or \"true\" as truthy. Anything else, including unset, leaves the surface unmounted. \"true\" is the documented idiom. The surface shares the Search surface's graph client and skills index, so it needs no variable beyond this flag."
  type        = string
  default     = "true"
}

# The values below reach this stack as plain values in each environment's
# env.auto.tfvars rather than through `terraform_remote_state`. A plain
# value copied from the owning stack's output keeps this stack's plan from
# ever depending on that stack having applied, the same rationale the `dcp`
# stack records for its own copies. `network.tf` and
# `datasets_migrate_job.tf` each declare more of the same shape, next to the
# resources that consume them.

# The website proxies `/api/*` to this service, so its origin is the one
# every download bundle link is built on.
variable "dfo_public_site_url" {
  description = "Origin of the public website, read by dfo-apis as `DFO_PUBLIC_SITE_URL`. Download bundles build every link on it, and the service and datasets worker refuse to start without it. A bare origin with no path or trailing slash."
  type        = string
}

variable "use_dev_mixer" {
  description = "Let the private v2 replay read the dev Cloud Run mixer alongside a copied graph release."
  type        = bool
  default     = false
  nullable    = false

  validation {
    condition = !var.use_dev_mixer || (
      var.project_id == "v2-fin-observatory" && var.namespace == "dfo-v2" &&
      var.region == "northamerica-northeast1" && !var.allow_unauthenticated &&
      var.datacommons_service_name == "dfo-dev-dc-datacommons-service" &&
      var.dc_spanner_instance_id == "dfo-dev-dc-instance" &&
      var.dc_spanner_database_id == "dfo-dev-dc-db" &&
      var.dc_spanner_connection_id == "dfo_dev_dc_spanner_connection" &&
      var.search_graph_base == "https://dfo-dev-dc-datacommons-service-zms5lj4zhq-nn.a.run.app" &&
      var.datasets_graph_base_url == "${var.search_graph_base}/core/api" &&
      var.datasets_sdmx_base_url == "${var.search_graph_base}/core/api" &&
      var.graph_dcp_base_url == "${var.search_graph_base}/core/api"
    )
    error_message = "Only the private dfo-v2 API in v2-fin-observatory may use the dev mixer. Match its service name, region, all four endpoints and the dev Spanner instance, database and BigQuery connection."
  }

  validation {
    condition = !var.use_dev_mixer || (
      var.graph_release_origin && !var.graph_release_enabled &&
      length(var.graph_release_withhold_datasets) == 0 &&
      !var.graph_publish_documents
    )
    error_message = "The v2 replay serves a copied release with origin data. Match dev declarations, disable the release builder and disable document publication."
  }
}

# The project holding the Data Commons deployment: its mixer, Spanner
# database and BigQuery connection. With use_dev_mixer, v2's two builders read
# dev's Spanner through it, and every grant that names it is read-only.
locals {
  datacommons_project_id       = var.use_dev_mixer ? "dev-fin-observatory" : var.project_id
  datacommons_service_resource = "projects/${local.datacommons_project_id}/locations/${var.region}/services/${var.datacommons_service_name}"
}

variable "datacommons_service_name" {
  description = "Cloud Run service name of this environment's Data Commons service, as the IAM member resource and the Cloud Run Admin API resource name take it. Copied from the `dcp` stack's `datacommons_service_name` output. graph_generation_access.tf's grant and main.tf's `DFO_GRAPH_GENERATION_SERVICE` both read it."
  type        = string
}

# Produced by dcp's vendored upstream module
# (git::https://github.com/datacommonsorg/datacommons.git//infra/dcp/modules/stack),
# not declared in this repo, so it is referenced by id rather than through a
# Terraform resource or data source this stack owns. The name is
# "${namespace}_dc_${connection_name}" with "-" replaced by "_"; with
# namespace "dfo-dev" and the default connection name "spanner_connection"
# that evaluates to "dfo_dev_dc_spanner_connection".
variable "dc_spanner_connection_id" {
  description = "Short id of the BigQuery connection dcp's vendored module creates for Spanner federation (google_bigquery_connection.spanner_connection in that module). The origin catalogue job's EXTERNAL_QUERY reads through it."
  type        = string
}

# Names dcp's vendored module derives its Spanner instance/database ids from
# (infra/stacks/dcp/variables.tf's spanner_instance_id/spanner_database_id,
# both empty by default there, which the module expands to
# "<instance_name>-dc-instance"/"-dc-db" with instance_name = namespace,
# "dfo-dev" in dev). Confirmed against the live instance with `gcloud spanner
# instances list` and `gcloud spanner databases list`.
variable "dc_spanner_instance_id" {
  description = "Spanner instance dcp's vendored module creates for Data Commons."
  type        = string
}

variable "dc_spanner_database_id" {
  description = "Spanner database dcp's vendored module creates for Data Commons."
  type        = string
}

variable "datasets_working_bucket_name" {
  description = "Name of the GCS bucket the Datasets API writes to while a dataset build is in progress. Copied from the `dcp` stack's `datasets_working_bucket_name` output."
  type        = string
}

variable "datasets_pinned_bucket_name" {
  description = "Name of the GCS bucket that holds published dataset artifacts referenced by digest. Copied from the `dcp` stack's `datasets_pinned_bucket_name` output."
  type        = string
}

variable "platform_postgres_instance_name" {
  description = "Name of the shared Cloud SQL instance from the `platform` stack. Copied from that stack's `instance_name` output."
  type        = string
}

variable "platform_postgres_connection_name" {
  description = "Connection name (project:region:instance) of the shared Cloud SQL instance from the `platform` stack, the value the Cloud SQL connector resolves an instance from. Copied from that stack's `connection_name` output."
  type        = string
}

variable "datasets_database_name" {
  description = "Name of the Datasets API's database on the shared Cloud SQL instance. Copied from the `dcp` stack's `datasets_database_name` output."
  type        = string
}

variable "presentation_database_name" {
  description = "Name of the Presentation API's database on the shared Cloud SQL instance. Copied from the `dcp` stack's `presentation_database_name` output."
  type        = string
}

variable "datasets_migrator_secret_id" {
  description = "Fully-qualified Secret Manager id (projects/.../secrets/...) of the secret holding the Datasets API migrator user's built-in password. Copied from the `dcp` stack's `datasets_migrator_secret_id` output."
  type        = string
}

variable "presentation_migrator_secret_id" {
  description = "Fully-qualified Secret Manager id (projects/.../secrets/...) of the secret holding the Presentation API migrator user's built-in password. Copied from the `dcp` stack's `presentation_migrator_secret_id` output."
  type        = string
}

variable "dfo_presentation_surface" {
  description = "Mounts the Presentation API surface when truthy. `dfo_apis.app._presentation_surface_enabled` reads this as `DFO_PRESENTATION_SURFACE`, strips and lowercases it, and treats \"1\" or \"true\" as truthy. Anything else, including unset, leaves the surface unmounted. \"true\" is the documented idiom. The surface's lifespan opens a pool against the presentation database and expects its schema present, which the presentation_migrate Job applies."
  type        = string
  default     = "true"
}

variable "datasets_first_party_principal_readers" {
  description = "IAM members granted secretAccessor on the datasets first-party principal secret alone, humans who need to read the value directly rather than through a running service. Empty by default: the `apis` and `ai` services carry the value between themselves through their own secret_env_vars grants, so no human needs read access until one does."
  type        = list(string)
  default     = []
}

variable "datasets_pin_principal_readers" {
  description = "IAM members granted secretAccessor on the datasets pin principal secret alone, humans who need to read the value directly rather than through a running service. Empty by default: the `apis` service mounts it directly and the `website` stack's service carries it through its own secret_env_vars grant, so no human needs read access until one does."
  type        = list(string)
  default     = []
}

variable "live_refresh_principal_readers" {
  description = "IAM members granted secretAccessor on the live-refresh principal secret alone, for humans who need to read the value directly. Empty by default, because the `apis` service mounts it directly and the `ai` and `website` stacks' services carry it through their own secret_env_vars grants, so no human needs read access until one does."
  type        = list(string)
  default     = []
}

variable "caller_principal_readers" {
  description = "IAM members granted secretAccessor on the caller principal secret alone, for humans who need to read the value directly. Empty by default, because the `apis` service mounts it directly and the `ai` and `website` stacks' services carry it through their own secret_env_vars grants, so no human needs read access until one does."
  type        = list(string)
  default     = []
}

variable "caller_hmac_key_readers" {
  description = "IAM members granted secretAccessor on the caller HMAC key secret alone, for humans who need to read the value directly. Empty by default, because the `apis` service mounts it directly and the `website` stack's service carries it through its own secret_env_vars grant, so no human needs read access until one does."
  type        = list(string)
  default     = []
}

# The UN System Data Commons is a stock Custom Data Commons federated with
# base Data Commons. The job reads its provenances and agency root groups
# over the public internet. It serves GET and POST to /v2/node anonymously.
# A build records UN rows and the places the UN front door refuses from the
# deployment it read, so the job, the apis service (main.tf) and the
# datasets worker (datasets_worker.tf) all set UN_GRAPH_BASE_URL from this
# one variable, the only name dfo-apis reads for it.
variable "un_graph_base_url" {
  description = "API root of the UN System Data Commons, down to and including `/core/api`, set as UN_GRAPH_BASE_URL on the origin catalogue job, the apis service and the datasets worker. The clients append `/v2/node` straight onto it."
  type        = string
  default     = "https://unsd-datacommons.gcp.un-icc.cloud/core/api"
}

variable "stateless_deletion_protection" {
  description = "Deletion protection for this stack's Cloud Run services and Jobs, the same flag the dcp stack passes to its Cloud Run resources. They hold no data of their own, so this guards against an accidental destroy or replace rather than data loss. Off in dfo-dev, so `terraform destroy` and replaces stay unblocked; on in dfo-prod."
  type        = bool
}

variable "datasets_worker_min_instances" {
  description = "Instances Cloud Run keeps warm for the datasets worker. 0 lets it scale to zero, and the first operation after an idle spell waits for a cold start. With cpu_idle, a warm instance bills at the idle rate between operations."
  type        = number
  default     = 0
}

# Each environment sets this in env.auto.tfvars, and it has no default, so a
# root that omits it fails at plan instead of opening the service. The apis
# service's only identity boundary is Cloud Run IAM. With allow_unauthenticated
# false, a caller reaches it by sending a Google ID token whose audience is the
# service URL, minted as an identity holding run.invoker on the service, or
# through `gcloud run services proxy` as a person who holds run.routes.invoke
# through a project role or run.invoker and run.viewer through the principals
# secret's invokers object.
variable "allow_unauthenticated" {
  description = "Grant roles/run.invoker on the apis service to allUsers. True lets any caller reach the run.app URL with no token. False admits the website and ai runtime service accounts (granted in their own stacks), the grants other files in this stack make on the service by resource reference (dev's eval_reader.tf and sdk_e2e.tf), the members in the principals secret's invokers object, and people who hold a project role with run.routes.invoke and reach the service through `gcloud run services proxy`."
  type        = bool
}

variable "search_jev_max_concurrency" {
  description = "Size of the Jev call semaphore in each apis process (SEARCH_JEV_MAX_CONCURRENCY). dfo-apis uses the value as the exact size, so setting it replaces the code default, which differs between releases. The apis image starts one uvicorn worker per instance, so the service-wide ceiling is this value times max_instances. Must stay below the 100 connections of the Jev HTTP client pool, because a call that waits for a pooled connection times out and opens the Jev breaker. Null leaves the variable unset."
  type        = number
  default     = null

  validation {
    condition     = var.search_jev_max_concurrency == null ? true : (var.search_jev_max_concurrency >= 1 && var.search_jev_max_concurrency < 100 && var.search_jev_max_concurrency == floor(var.search_jev_max_concurrency))
    error_message = "search_jev_max_concurrency must be null or a whole number from 1 to 99, below the Jev client's 100-connection pool."
  }
}

variable "datasets_recipe_write_fence" {
  description = "Whether the apis service sets DATASETS_RECIPE_WRITE_FENCE=true, so the publish and recipe routes refuse with request_invalid a recipe stating version 1 that the rewrite cannot bring to version 2, and store nothing. dfo-apis deploy/README.md, \"Recipe migration to schema version 2\", gives when it turns on and off. False leaves the variable unset."
  type        = bool
  default     = false
}

variable "datasets_analysis_refuse_unmigrated_recipes" {
  description = "Whether the apis service sets DATASETS_ANALYSIS_REFUSE_UNMIGRATED_RECIPES=true, so the analysis route refuses with recipe_not_migrated a derived root whose recipe is not at version 2. dfo-apis deploy/README.md, \"Recipe migration to schema version 2\", turns it on only once the dfo-ai release that replays version 2 alone serves. False leaves the variable unset."
  type        = bool
  default     = false
}

variable "search_measurement" {
  description = "Enable structured request and surface startup timings."
  type        = bool
  default     = false
}

variable "graph_publish_documents" {
  description = "Prepare Graph documents in both publisher jobs before enabling warm readiness."
  type        = bool
  default     = false

  validation {
    condition     = !var.graph_publish_documents || var.graph_release_serving
    error_message = "Serve a published graph release before enabling document publication."
  }

  validation {
    condition     = !var.graph_publish_documents || trimsuffix(var.graph_dcp_base_url, "/") == trimsuffix(var.datasets_graph_base_url, "/")
    error_message = "Document publishers and the Graph API must use the same mixer."
  }
}

variable "warm_start_sample_seconds" {
  description = "Slowest measured end-to-end cold start in seconds on the candidate with startup timing enabled. Include container startup and all surface lifespans."
  type        = number
  default     = null
}

variable "warm_before_ready" {
  description = "Require a release with published documents, await warmup and keep CPU allocated."
  type        = bool
  default     = false
  validation {
    condition     = !var.warm_before_ready || (var.graph_publish_documents && var.graph_release_coverage)
    error_message = "Publish Graph documents and serve release coverage before requiring warm readiness."
  }
  validation {
    condition     = !var.warm_before_ready || try(var.warm_start_sample_seconds > 0 && var.warm_start_sample_seconds < 240, false)
    error_message = "Measure cold starts with DFO_STARTUP_TIMINGS before warm rollout. Supply a positive warm_start_sample_seconds below the 240s probe limit."
  }
}

variable "apis_cpu" {
  description = "vCPU limit of each API instance. Cloud Run allows at most 4 GiB of memory on one vCPU and 8 GiB on two. The inline build slots follow it: one per vCPU, with one kept for signed-in callers from two vCPUs up."
  type        = string
  default     = "1"

  validation {
    condition     = contains(["1", "2", "4"], var.apis_cpu)
    error_message = "Set apis_cpu to \"1\", \"2\" or \"4\"."
  }
}

variable "apis_memory" {
  description = "Memory limit of each API instance, in Mi or Gi. The coverage-backed Search and Datasets surfaces can hold the old and new index at once during a recheck, so the limit covers that peak. A graph release swap holds the old and new release in memory at once as well."
  type        = string
  default     = "4Gi"

  validation {
    condition     = can(regex("^[0-9]+(Mi|Gi)$", var.apis_memory))
    error_message = "Give apis_memory in Mi or Gi, for example \"4Gi\"."
  }

  validation {
    condition = try(
      tonumber(regex("^([0-9]+)(Mi|Gi)$", var.apis_memory)[0]) * (regex("^([0-9]+)(Mi|Gi)$", var.apis_memory)[1] == "Gi" ? 1024 : 1) <= lookup({ "1" = 4096, "2" = 8192, "4" = 16384 }, var.apis_cpu, 0),
      false
    )
    error_message = "Cloud Run allows at most 4 GiB of memory on one vCPU, 8 GiB on two and 16 GiB on four. Raise apis_cpu for more."
  }
}

variable "apis_min_instances" {
  description = "API instances kept running without traffic. Each is billed all month."
  type        = number
  default     = 1
}

variable "apis_max_instances" {
  description = "Most API instances over the revisions that receive traffic. Each can hold 12 database connections, so raise it only with the max_connections budget in infra/stacks/platform/main.tf."
  type        = number
  default     = 5

  validation {
    condition     = var.apis_max_instances >= max(var.apis_min_instances, 1)
    error_message = "apis_max_instances must be at least 1 and at least apis_min_instances."
  }
}

variable "apis_cpu_always_allocated" {
  description = "Keep the API's CPU allocated between requests. warm_before_ready keeps it allocated as well."
  type        = bool
  default     = false
}

variable "apis_max_request_concurrency" {
  description = "Most requests one API instance serves at once. Null leaves the service's live value in place, since the provider keeps a value it is not given. Production's API runs at 160, a value no file in this repository sets."
  type        = number
  default     = null
}

variable "datasets_materialise_budget_bytes" {
  description = "Bytes the frames alive at once on one API instance may reserve (DATASETS_MATERIALISE_BUDGET_BYTES). Callers other than Studio get this less 480 MiB, so a lower value also lowers the most rows their calculations may read. The worker and the Jobs size their own. Null leaves the dfo-apis default, 1,440 MiB."
  type        = number
  default     = null

  validation {
    condition     = var.datasets_materialise_budget_bytes == null ? true : (var.datasets_materialise_budget_bytes >= 960 * 1024 * 1024 && var.datasets_materialise_budget_bytes == floor(var.datasets_materialise_budget_bytes))
    error_message = "datasets_materialise_budget_bytes must be null or a whole number of at least 1006632960 (960 MiB): dfo-apis refuses to start when one build and Studio's reserve, 480 MiB each, do not fit."
  }
}

variable "apis_liveness_probe" {
  description = "Restart an API instance whose GET /livez fails three checks in a row, 10 seconds apart. Turn on only for an image that serves /livez."
  type        = bool
  default     = false
}

variable "graph_bound_reads" {
  description = "Default foreground Search graph reads to 2.5 seconds after admission when the caller provides no explicit deadline. The request deadline always applies."
  type        = bool
  default     = false
}

variable "graph_hedge_p90_ms" {
  description = "Measured endpoint p90s in milliseconds. Empty disables all graph duplicates."
  type        = map(number)
  default     = {}
  validation {
    condition     = alltrue([for path, ms in var.graph_hedge_p90_ms : var.graph_bound_reads && contains(["/v2/resolve", "/v2/node", "/v2/observation", "un/v2/resolve", "un/v2/node", "un/v2/observation"], path) && ms > 0 && ms < 2500])
    error_message = "Set a positive p90 below the read cap for a bounded graph endpoint."
  }
}

variable "search_stream_accepted" {
  description = "Send accepted before generation refresh on Search streams."
  type        = bool
  default     = false
}

variable "apis_refresh_probe" {
  description = "Call the API's GET /internal/refresh on every instance each minute, so graph release and origin catalogue swaps run with CPU allocated. Set it only once the serving image has the route: five failures in a row restart the instance. Unset it before rolling back to an image without the route."
  type        = bool
  default     = false

  validation {
    condition     = !(var.apis_refresh_probe && var.apis_liveness_probe)
    error_message = "Set apis_refresh_probe or apis_liveness_probe, not both: Cloud Run takes one liveness probe per container."
  }
}
