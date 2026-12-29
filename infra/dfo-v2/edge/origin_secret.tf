# The secret Cloudflare adds to each request it forwards. Cloud Armor compares
# it, so its value is in this root's state and in the policy's rules, and
# infra/dfo-prod/edge reads it from Secret Manager to send it.
locals {
  origin_header_name = "x-dfo-edge-auth"
}

# Alphanumeric only, so the value needs no escaping in the Cloud Armor rule.
resource "random_password" "origin" {
  for_each = toset(var.origin_secret_generations)

  length  = 48
  special = false
}

# One secret for each generation, so a rotation never changes what a reader
# pinned to the old one gets.
resource "google_secret_manager_secret" "origin" {
  for_each  = toset(var.origin_secret_generations)
  secret_id = "${var.namespace}-api-edge-origin-${each.key}"

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "origin" {
  for_each    = toset(var.origin_secret_generations)
  secret      = google_secret_manager_secret.origin[each.key].id
  secret_data = random_password.origin[each.key].result
}

resource "google_secret_manager_secret_iam_member" "origin_readers" {
  for_each = {
    for pair in setproduct(var.origin_secret_generations, var.origin_secret_readers) :
    join(" ", pair) => { generation = pair[0], member = pair[1] }
  }
  secret_id = google_secret_manager_secret.origin[each.value.generation].id
  role      = "roles/secretmanager.secretAccessor"
  member    = each.value.member
}
