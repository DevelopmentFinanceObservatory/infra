ga4_export_dataset     = "analytics_556773461"
billing_export_dataset = "billing_export"

# The projects model_spend_daily keeps, by project id, with the caller each
# one's spend belongs to. gen-lang-client-0530528735 is the AI Studio project
# that holds every prod Gemini caller's key, one key per caller.
spend_callers = {
  "prod-fin-observatory"       = "platform"
  "gen-lang-client-0530528735" = "gemini-shared-key"
}
