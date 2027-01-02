# A billing budget notifies. It caps no spend and stops no request.
locals {
  gemini_budget_enabled = var.billing_account_id != "" && length(var.gemini_key_projects) > 0
  gemini_budgets        = local.gemini_budget_enabled ? var.gemini_key_projects : {}

  # Billing catalog id of the "Gemini API" service
  # (generativelanguage.googleapis.com), from GET
  # https://cloudbilling.googleapis.com/v1/services.
  gemini_billing_service = "services/AEFD-7695-64FA"
}

resource "google_project_service" "budget_apis" {
  for_each = local.gemini_budget_enabled ? toset([
    "billingbudgets.googleapis.com",
    "monitoring.googleapis.com",
  ]) : toset([])

  service            = each.key
  disable_on_destroy = false
}

# An email channel takes one address, so each recipient gets a channel.
resource "google_monitoring_notification_channel" "budget_email" {
  for_each = local.gemini_budget_enabled ? toset(nonsensitive(keys(local.principals.budget_alerts))) : toset([])

  display_name = "Gemini budget alerts: ${each.key}"
  type         = "email"
  labels = {
    email_address = local.principals.budget_alerts[each.key]
  }

  depends_on = [google_project_service.budget_apis]
}

resource "google_billing_budget" "gemini" {
  for_each = local.gemini_budgets

  billing_account = var.billing_account_id
  display_name    = "Gemini API spend: ${each.key}"

  budget_filter {
    projects = ["projects/${each.value.project_number}"]
    services = [local.gemini_billing_service]
  }

  amount {
    specified_amount {
      currency_code = "USD"
      units         = tostring(each.value.budget_usd)
    }
  }

  threshold_rules {
    threshold_percent = 0.5
  }
  threshold_rules {
    threshold_percent = 0.9
  }
  threshold_rules {
    threshold_percent = 1.0
  }
  threshold_rules {
    threshold_percent = 1.0
    spend_basis       = "FORECASTED_SPEND"
  }

  all_updates_rule {
    monitoring_notification_channels = [for c in google_monitoring_notification_channel.budget_email : c.id]
    disable_default_iam_recipients   = false
  }

  depends_on = [google_project_service.budget_apis]
}
