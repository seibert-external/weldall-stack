# Own domain (optional, var.domain): a global external Application Load Balancer with a
# serverless NEG on the Cloud Run service weldall, a fixed global IPv4 address, a
# Google-managed certificate and a redirect from HTTP to HTTPS on the same address.
#
# Nothing here waits for DNS or for the certificate: apply creates the resources and
# returns, the certificate stays PROVISIONING until the A record points to the address
# and Google has validated it (see outputs certificate_status_command and lb_ip_address).
#
# None of these resources depends on deploy_services: the serverless NEG references the
# service by name, so the address is known after stage 1 and can go to whoever manages DNS
# while the remaining setup continues.

locals {
  domain_enabled = var.domain != null
  # A new domain needs a new certificate; the name changes with it so that
  # create_before_destroy can attach the new one before the old one is deleted.
  certificate_name = local.domain_enabled ? "weldall-${substr(sha1(var.domain), 0, 8)}" : null
}

resource "google_compute_global_address" "weldall" {
  count = local.domain_enabled ? 1 : 0

  project    = var.project
  name       = "weldall-ip"
  ip_version = "IPV4"

  # The DNS record of the domain points to this address. Deleting it releases the
  # address for good; a new one has a different IP and needs a new DNS record.
  deletion_policy = var.deletion_protection ? "PREVENT" : "DELETE"

  depends_on = [google_project_service.this]
}

resource "google_compute_managed_ssl_certificate" "weldall" {
  count = local.domain_enabled ? 1 : 0

  project = var.project
  name    = local.certificate_name

  managed {
    domains = [var.domain]
  }

  lifecycle {
    create_before_destroy = true
  }

  depends_on = [google_project_service.this]
}

# TLS 1.2 or newer; the default policy of a load balancer still accepts TLS 1.0.
resource "google_compute_ssl_policy" "weldall" {
  count = local.domain_enabled ? 1 : 0

  project         = var.project
  name            = "weldall-tls"
  profile         = "MODERN"
  min_tls_version = "TLS_1_2"

  depends_on = [google_project_service.this]
}

resource "google_compute_region_network_endpoint_group" "weldall" {
  count = local.domain_enabled ? 1 : 0

  project               = var.project
  name                  = "weldall-neg"
  region                = var.region
  network_endpoint_type = "SERVERLESS"

  cloud_run {
    service = local.service_name
  }

  depends_on = [google_project_service.this]
}

resource "google_compute_backend_service" "weldall" {
  count = local.domain_enabled ? 1 : 0

  project               = var.project
  name                  = "weldall-backend"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  # Ignored for serverless NEGs; set to keep the plan stable.
  protocol = "HTTPS"

  backend {
    group = google_compute_region_network_endpoint_group.weldall[0].id
  }
}

resource "google_compute_url_map" "weldall" {
  count = local.domain_enabled ? 1 : 0

  project         = var.project
  name            = "weldall-https"
  default_service = google_compute_backend_service.weldall[0].id
}

resource "google_compute_target_https_proxy" "weldall" {
  count = local.domain_enabled ? 1 : 0

  project          = var.project
  name             = "weldall-https"
  url_map          = google_compute_url_map.weldall[0].id
  ssl_certificates = [google_compute_managed_ssl_certificate.weldall[0].id]
  ssl_policy       = google_compute_ssl_policy.weldall[0].id
}

resource "google_compute_global_forwarding_rule" "weldall_https" {
  count = local.domain_enabled ? 1 : 0

  project               = var.project
  name                  = "weldall-https"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  ip_protocol           = "TCP"
  ip_address            = google_compute_global_address.weldall[0].id
  port_range            = "443"
  target                = google_compute_target_https_proxy.weldall[0].id
}

# Port 80 on the same address answers every request with a redirect to HTTPS.
resource "google_compute_url_map" "weldall_redirect" {
  count = local.domain_enabled ? 1 : 0

  project = var.project
  name    = "weldall-http-redirect"

  default_url_redirect {
    https_redirect         = true
    redirect_response_code = "MOVED_PERMANENTLY_DEFAULT"
    strip_query            = false
  }
}

resource "google_compute_target_http_proxy" "weldall_redirect" {
  count = local.domain_enabled ? 1 : 0

  project = var.project
  name    = "weldall-http-redirect"
  url_map = google_compute_url_map.weldall_redirect[0].id
}

resource "google_compute_global_forwarding_rule" "weldall_http" {
  count = local.domain_enabled ? 1 : 0

  project               = var.project
  name                  = "weldall-http"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  ip_protocol           = "TCP"
  ip_address            = google_compute_global_address.weldall[0].id
  port_range            = "80"
  target                = google_compute_target_http_proxy.weldall_redirect[0].id
}
