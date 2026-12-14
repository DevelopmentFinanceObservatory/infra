# search_catalogue.tf keys the search catalogue Job's Gemini key grant by
# secret id. This moves the unkeyed grant on dfo-dev-gemini-api-key to that
# secret's key, where gemini_api_key_retained_secret_ids keeps it, so the
# plan changes no binding on the old secret.
moved {
  from = google_secret_manager_secret_iam_member.search_catalogue_job_gemini_accessor
  to   = google_secret_manager_secret_iam_member.search_catalogue_job_gemini_accessor["dfo-dev-gemini-api-key"]
}
