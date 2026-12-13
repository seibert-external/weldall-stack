data "google_project" "this" {
  project_id = var.project

  depends_on = [google_project_service.this]
}

locals {
  service_name       = "weldall"
  proxy_service_name = "weldall-discovery-proxy"
  database_name      = "weldall"

  # Cloud Run's deterministic URL is known before the first deployment. With an own
  # domain, the load balancer in domain.tf serves Weldall there instead.
  run_app_url = "https://${local.service_name}-${data.google_project.this.number}.${var.region}.run.app"
  issuer_url  = var.domain != null ? "https://${var.domain}" : local.run_app_url

  # The secrets Weldall reads. Terraform creates them without a version;
  # scripts/generate-secrets.sh adds the values directly in Secret Manager.
  secrets = merge({
    BETTER_AUTH_SECRET                = "weldall-better-auth-secret"
    WELDALL_SETUP_TOKEN               = "weldall-setup-token"
    WELDALL_CREDENTIAL_ENCRYPTION_KEY = "weldall-credential-encryption-key"
    WELDALL_CONNECTOR_KEK             = "weldall-connector-kek"
    WELDALL_SIGNING_PRIVATE_JWK       = "weldall-signing-private-jwk"
    WELDALL_SIGNING_PUBLIC_JWK        = "weldall-signing-public-jwk"
    WELDALL_SIGNING_KID               = "weldall-signing-kid"
    }, var.install == null ? {} : {
    WELDALL_INSTALL_OIDC_CLIENT_SECRET = "weldall-install-oidc-client-secret"
  })
}

resource "google_project_service" "this" {
  for_each = toset(concat([
    "cloudresourcemanager.googleapis.com",
    "iam.googleapis.com",
    "run.googleapis.com",
    "secretmanager.googleapis.com",
    # Also called by the Cloud SQL Auth Proxy at runtime.
    "sqladmin.googleapis.com",
    ],
    # Load balancer, address and certificate of an own domain.
    var.domain != null ? ["compute.googleapis.com"] : [],
  ))

  project = var.project
  service = each.value

  # Other workloads in the project may use these APIs; destroying Weldall must not switch them off.
  disable_on_destroy = false
}
