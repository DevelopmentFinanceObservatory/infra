# dfo.tf keys the serving SA's Gemini key grant by secret id. This moves the
# unkeyed grant on dfo-dev-gemini-api-key to that secret's key, where
# gemini_api_key_retained_secret_ids keeps it, so the plan changes no binding
# on the old secret.
moved {
  from = google_secret_manager_secret_iam_member.serving_sa_gemini_key
  to   = google_secret_manager_secret_iam_member.serving_sa_gemini_key["dfo-dev-gemini-api-key"]
}
