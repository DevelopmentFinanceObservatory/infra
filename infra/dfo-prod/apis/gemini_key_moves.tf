# search_catalogue.tf keys the search catalogue Job's Gemini key grant by
# secret id. This moves the unkeyed grant on the Job's current secret to that
# secret's key, so the plan changes no binding.
moved {
  from = google_secret_manager_secret_iam_member.search_catalogue_job_gemini_accessor
  to   = google_secret_manager_secret_iam_member.search_catalogue_job_gemini_accessor["dfo-prod-search-catalogue-gemini-api-key"]
}
