# See README.md, "Gemini spend budget".
billing_account_id = "01DF62-098921-D8D05A"

# One budget per project, since budgets and Gemini rate limits apply per
# project. dev-services has one key per dev service. evals is the AI Studio
# project "DFO evals" (gen-lang-client-0505162649), with the apis eval gate's
# key and one key per person for experiments. Its budget sits above the gate's
# monthly spend of about 1,200 USD.
gemini_key_projects = {
  dev-services = { project_number = "41292283861" }
  evals        = { project_number = "11144342903", budget_usd = 1500 }
}
