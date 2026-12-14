# Inputs for the Gemini spend budgets (budget.tf) and the Generative Language
# API in dev-fin-observatory (gemini_keys.tf). See README.md "Gemini spend
# budget".
billing_account_id = "01DF62-098921-D8D05A"

# Dev's Gemini keys sit in two projects, one budget each, since budgets and
# Gemini rate limits apply per project. dev-fin-observatory holds one key per
# dev service: apis, the search catalogue Job, ai and the dcp prototype app.
# The evals AI Studio project, "DFO evals" (gen-lang-client-0505162649),
# holds the apis eval gate's key and one key per person for experiments. Its
# 1500 USD budget sits above the gate's November spend of about 1,200 USD.
gemini_key_projects = {
  dev-services = { project_number = "41292283861" }
  evals        = { project_number = "11144342903", budget_usd = 1500 }
}
