# Enabled where the Gemini keys sit in this environment's project, as in dev.
# Prod's keys sit in an AI Studio project with the API already enabled. The keys
# and their secrets are made by hand, since a key Terraform created would sit in
# plain text in state.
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
