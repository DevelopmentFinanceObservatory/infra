output "landing_bucket_name" {
  description = "Name of the pipelines' landing bucket."
  value       = google_storage_bucket.landing.name
}

output "exports_bucket_name" {
  description = "Name of the pipelines' export bucket."
  value       = google_storage_bucket.exports.name
}

output "bigquery_dataset_ids" {
  description = "IDs of the BigQuery datasets the pipelines load into."
  value       = [for dataset in google_bigquery_dataset.pipelines : dataset.dataset_id]
}

output "runtime_service_account_email" {
  description = "Email of the service account the pipelines run as."
  value       = google_service_account.runtime.email
}
