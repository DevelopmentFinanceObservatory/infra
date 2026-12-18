variable "project_id" {
  description = "GCP project this environment deploys into."
  type        = string
}

variable "namespace" {
  description = "Prefix for this environment's resource names, such as dfo-prod."
  type        = string
}

variable "region" {
  description = "Default GCP region for regional resources."
  type        = string
}

variable "ingestion_workflow_service_account_email" {
  description = "Email of the dcp ingestion workflow's service account (dcp output ingestion_workflow_service_account_email), which the pipelines start the workflow as."
  type        = string
}

variable "ingestion_artifacts_bucket_name" {
  description = "Name of the dcp artifacts bucket (dcp output storage_artifacts_bucket_name), where ingestion stages import bundles."
  type        = string
}
