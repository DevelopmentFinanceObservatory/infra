output "api_address" {
  description = "The api_address value for infra/dfo-prod/edge, which creates the DNS records and the Access rules from it. It holds the origin secret's name and not its value."
  value = {
    name          = var.api_name
    ipv4          = google_compute_global_address.api.address
    origin_secret = google_secret_manager_secret_version.origin[var.origin_secret_generations[length(var.origin_secret_generations) - 1]].name
    certificate_records = {
      for key, authorization in google_certificate_manager_dns_authorization.api : key => {
        name = trimsuffix(authorization.dns_resource_record[0].name, ".")
        data = trimsuffix(authorization.dns_resource_record[0].data, ".")
      }
    }
  }
}
