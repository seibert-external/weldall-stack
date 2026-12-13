output "issuer_url" {
  description = "WELDALL_ISSUER: the public URL of Weldall, https://DOMAIN with an own domain, otherwise the run.app URL."
  value       = local.issuer_url
}

output "lb_ip_address" {
  description = "Fixed IPv4 address of the load balancer for the DNS A record of the domain, or null without a domain."
  value       = local.domain_enabled ? google_compute_global_address.weldall[0].address : null
}

output "certificate_name" {
  description = "Name of the Google-managed certificate of the domain, or null without a domain."
  value       = local.domain_enabled ? google_compute_managed_ssl_certificate.weldall[0].name : null
}

output "certificate_status_command" {
  description = "Command that shows the provisioning status of the certificate (ACTIVE when done), or null without a domain."
  value       = local.domain_enabled ? "gcloud compute ssl-certificates describe ${google_compute_managed_ssl_certificate.weldall[0].name} --global --project ${var.project} --format=\"get(managed.status,managed.domainStatus)\"" : null
}

output "service_name" {
  description = "Name of the Weldall Cloud Run service."
  value       = local.service_name
}

output "discovery_proxy_url" {
  description = "Deterministic URL of the discovery proxy, or null when it is not deployed."
  value       = var.deploy_services && var.deploy_discovery_proxy ? "https://${local.proxy_service_name}-${data.google_project.this.number}.${var.region}.run.app" : null
}

output "instance_name" {
  description = "Name of the Cloud SQL instance."
  value       = google_sql_database_instance.weldall.name
}

output "instance_connection_name" {
  description = "Connection name PROJECT:REGION:INSTANCE of the Cloud SQL instance."
  value       = google_sql_database_instance.weldall.connection_name
}

output "database_name" {
  description = "Name of the Weldall database."
  value       = google_sql_database.weldall.name
}

output "database_user" {
  description = "IAM database user of weldall-run (the grant script's --db-user)."
  value       = google_sql_user.weldall_run.name
}

output "weldall_service_account" {
  description = "E-mail of the service account Weldall runs as."
  value       = google_service_account.weldall_run.email
}

output "discovery_proxy_service_account" {
  description = "E-mail of the service account of the discovery proxy, or null when it is not deployed."
  value       = var.deploy_discovery_proxy ? google_service_account.discovery_proxy[0].email : null
}

output "secret_ids" {
  description = "Weldall's Secret Manager secrets. generate-secrets.sh fills the seven fixed ones; weldall-install-oidc-client-secret (only while install is set) is added by hand."
  value       = sort(values(local.secrets))
}

output "project_number" {
  description = "Number of the project, part of every run.app URL."
  value       = data.google_project.this.number
}
