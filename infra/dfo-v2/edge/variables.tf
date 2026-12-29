variable "project_id" {
  description = "GCP project of the v2 environment."
  type        = string
}

variable "region" {
  description = "Region of the API's Cloud Run service."
  type        = string
}

variable "namespace" {
  description = "Prefix for resource names."
  type        = string
}

variable "domain" {
  description = "Cloudflare zone the address belongs to."
  type        = string
}

variable "api_name" {
  description = "First label of the API's address, such as api-trial. infra/dfo-prod/edge takes the same name in its api_address variable, from this root's api_address output."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,40}[a-z0-9]$", var.api_name)) && var.api_name != "api"
    error_message = "Name one DNS label other than api, which is the production address."
  }
}

variable "apis_service_name" {
  description = "Cloud Run service the load balancer sends every request to."
  type        = string
}

variable "origin_secret_generations" {
  description = "Generations of the origin secret Cloud Armor admits, newest last. A rotation adds one, moves Cloudflare to it, then drops the old one, so no request is refused on the way."
  type        = list(string)
  default     = ["1"]

  validation {
    condition     = length(var.origin_secret_generations) >= 1 && length(var.origin_secret_generations) <= 2 && length(distinct(var.origin_secret_generations)) == length(var.origin_secret_generations)
    error_message = "Name one generation, or two different ones during a rotation."
  }
}

variable "origin_secret_readers" {
  description = "IAM members who may read the origin secret, whose value infra/dfo-prod/edge puts in its Cloudflare rule: the identity that applies that root and the one that plans its pull requests, since every plan reads the secret."
  type        = list(string)
  default     = []
}

variable "cloudflare_ipv4_ranges" {
  description = "Cloudflare's published IPv4 ranges (https://www.cloudflare.com/ips-v4), which every proxied request comes from. Compare with that list before an apply: a missing range refuses the visitors it serves."
  type        = list(string)
  default = [
    "173.245.48.0/20",
    "103.21.244.0/22",
    "103.22.200.0/22",
    "103.31.4.0/22",
    "141.101.64.0/18",
    "108.162.192.0/18",
    "190.93.240.0/20",
    "188.114.96.0/20",
    "197.234.240.0/22",
    "198.41.128.0/17",
    "162.158.0.0/15",
    "104.16.0.0/13",
    "104.24.0.0/14",
    "172.64.0.0/13",
    "131.0.72.0/22",
  ]

  validation {
    condition     = length(var.cloudflare_ipv4_ranges) > 0 && alltrue([for range in var.cloudflare_ipv4_ranges : can(cidrnetmask(range)) && !endswith(range, "/0")])
    error_message = "List IPv4 CIDR ranges, none of them the whole internet."
  }
}
