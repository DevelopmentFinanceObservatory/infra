# dfo.tf keys the serving SA's Gemini key grant by secret id. This moves the
# unkeyed grant on the service's current secret to that secret's key, so the
# plan changes no binding.
moved {
  from = google_secret_manager_secret_iam_member.serving_sa_gemini_key
  to   = google_secret_manager_secret_iam_member.serving_sa_gemini_key["dfo-prod-dcp-gemini-api-key"]
}
