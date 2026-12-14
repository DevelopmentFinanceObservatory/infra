# The Generative Language API in this environment's own project, enabled when
# gemini_key_projects (budget.auto.tfvars) lists the project, so the Gemini
# keys made in it can call Gemini. Dev lists dev-fin-observatory, which holds
# one key per dev service. Prod's keys sit in gen-lang-client-0530528735, an
# AI Studio project with the API already enabled, so prod enables nothing
# here. The keys and the secrets that hold them are made by hand, since a key
# Terraform created would sit in plain text in state.
locals {
  gemini_keys_in_project = contains(
    [for p in values(var.gemini_key_projects) : p.project_number],
    data.google_project.this.number,
  )
}

resource "google_project_service" "generativelanguage" {
  count = local.gemini_keys_in_project ? 1 : 0

  service            = "generativelanguage.googleapis.com"
  disable_on_destroy = false
}
