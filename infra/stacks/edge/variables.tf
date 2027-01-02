variable "project_id" {
  description = "GCP project this environment deploys into."
  type        = string
}

variable "region" {
  description = "Region of the website's Cloud Run service, where the serverless network endpoint group lives."
  type        = string
}

variable "namespace" {
  description = "Prefix for this environment's resource names, such as dfo-prod."
  type        = string
}

variable "domain" {
  description = "Apex domain the load balancer serves. The managed certificate covers it and its wildcard."
  type        = string
}

variable "website_service_name" {
  description = "Name of the website's Cloud Run service in var.region, which the load balancer routes every request to."
  type        = string
}

variable "lb_log_sample_rate" {
  description = "Fraction of requests the backend service logs to Cloud Logging, from 0 to 1."
  type        = number
  default     = 1

  validation {
    condition     = var.lb_log_sample_rate >= 0 && var.lb_log_sample_rate <= 1
    error_message = "lb_log_sample_rate must be between 0 and 1."
  }
}

variable "origin_auth_header_name" {
  description = "Request header Cloudflare adds and Cloud Armor checks to admit a request. Lower case, because Cloud Armor matches header names in lower case."
  type        = string
  default     = "x-dfo-edge-auth"

  validation {
    condition     = can(regex("^[a-z0-9-]+$", var.origin_auth_header_name))
    error_message = "origin_auth_header_name must be lower-case letters, digits, and hyphens."
  }
}

variable "cloudflare_zone_id" {
  description = "Cloudflare zone id of var.domain. Given directly so the token needs no Zone Read lookup."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{32}$", var.cloudflare_zone_id))
    error_message = "cloudflare_zone_id must be a 32-character hex string."
  }
}

variable "serve_from_lb" {
  description = "Point the apex and www records at the load balancer. False keeps them on the holding page."
  type        = bool
  default     = false
}

variable "edge_api_requests_per_minute" {
  description = "Requests one IP may send to the data API routes in 60 s before Cloudflare blocks it for 10 minutes."
  type        = number

  validation {
    condition     = var.edge_api_requests_per_minute >= 1 && floor(var.edge_api_requests_per_minute) == var.edge_api_requests_per_minute
    error_message = "edge_api_requests_per_minute must be a whole number of at least 1."
  }
}

variable "edge_studio_requests_per_minute" {
  description = "Requests one IP may send to the Studio routes in 60 s before Cloudflare blocks it for 10 minutes."
  type        = number

  validation {
    condition     = var.edge_studio_requests_per_minute >= 1 && floor(var.edge_studio_requests_per_minute) == var.edge_studio_requests_per_minute
    error_message = "edge_studio_requests_per_minute must be a whole number of at least 1."
  }
}

variable "preview_access_email_domains" {
  description = "Email domains Cloudflare Access admits to the preview host, such as one.org."
  type        = list(string)
}

variable "preview_access_emails" {
  description = "Individual email addresses Cloudflare Access admits to the preview host, beyond preview_access_email_domains."
  type        = list(string)
  default     = []
}

variable "edge_cache_enabled" {
  description = "Create the cache rule in cloudflare_rules.tf. True requires the edge-logs stack's Logpush job, so every read the edge answers from its cache is logged. Turn it on only once scripts/check-edge-logpush.sh finds lines in the bucket."
  type        = bool
  default     = false
}

variable "edge_v2_cache_enabled" {
  description = "Add the /v2 rule to the cache ruleset in cloudflare_rules.tf, so the edge stores the API's /v2 GET responses that its Cache-Control marks public. Requires edge_cache_enabled, whose ruleset carries the rule. Keep it false until the conditions in infra/dfo-prod/edge/README.md hold."
  type        = bool
  default     = false

  validation {
    condition     = !var.edge_v2_cache_enabled || var.edge_cache_enabled
    error_message = "edge_v2_cache_enabled adds a rule to the ruleset edge_cache_enabled creates, so it requires edge_cache_enabled."
  }
}

variable "edge_cache_logpush_check" {
  description = "Read the Logpush job for the cache rule's precondition while edge_cache_enabled is true. Every Logpush read needs Logs Write, so plan-prod.yml sets it false for pull-request plans, whose token is read-only and which apply nothing. Every apply keeps the default."
  type        = bool
  default     = true
}

variable "edge_v2_rate_limit_enabled" {
  description = "Count /v2 requests, except /v2/mcp, against the data API per-IP limit. Off leaves the limit's expression as it is for /api/v1."
  type        = bool
  default     = false
}
