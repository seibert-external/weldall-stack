# Weldall with the Cloud SQL Auth Proxy as a sidecar. Weldall connects to
# 127.0.0.1:5432 without a password; the proxy logs in to Cloud SQL as the
# service account weldall-run (automatic IAM database authentication).
resource "google_cloud_run_v2_service" "weldall" {
  count = var.deploy_services ? 1 : 0

  project  = var.project
  name     = local.service_name
  location = var.region
  # With an own domain, only the load balancer reaches the service; its run.app URL
  # answers 404 from the internet.
  ingress = local.domain_enabled ? "INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER" : "INGRESS_TRAFFIC_ALL"

  deletion_protection = var.deletion_protection

  template {
    service_account = google_service_account.weldall_run.email

    scaling {
      # Exactly one Weldall instance: part of the DPoP replay protection lives in
      # process memory. The limit applies per revision.
      min_instance_count = var.min_instances
      max_instance_count = 1
    }

    # Ingress container: the only one that declares a port.
    containers {
      name  = "weldall"
      image = var.weldall_digest == null ? "${var.weldall_image}:${var.weldall_version}" : "${var.weldall_image}@${var.weldall_digest}"

      # Start only after cloud-sql-proxy passed its startup probe, so that the
      # entrypoint's "prisma migrate deploy" finds the database listener.
      depends_on = ["cloud-sql-proxy"]

      ports {
        name           = "http1"
        container_port = 3000
      }

      resources {
        limits = {
          cpu    = "1000m"
          memory = var.memory
        }
        # CPU only during requests, as without a resources block; it must be explicit here.
        cpu_idle = true
      }

      env {
        name  = "WELDALL_ISSUER"
        value = local.issuer_url
      }

      # No password: the proxy authenticates as weldall-run. "@" in the user name is
      # percent-encoded. sslmode=disable: the hop to the proxy stays inside the
      # instance; the proxy encrypts the connection to Cloud SQL (TLS 1.3).
      env {
        name  = "POSTGRES_URL"
        value = "postgresql://${urlencode(google_sql_user.weldall_run.name)}@127.0.0.1:5432/${google_sql_database.weldall.name}?sslmode=disable"
      }

      # First installation without the browser form; Weldall ignores these after it.
      dynamic "env" {
        for_each = var.install == null ? {} : merge({
          WELDALL_INSTALL_ADMIN_EMAIL    = var.install.admin_email
          WELDALL_INSTALL_OIDC_ISSUER    = var.install.oidc_issuer
          WELDALL_INSTALL_OIDC_CLIENT_ID = var.install.oidc_client_id
          }, length(var.install.allowed_email_domains) == 0 ? {} : {
          WELDALL_INSTALL_OIDC_ALLOWED_EMAIL_DOMAINS = join(",", var.install.allowed_email_domains)
        })
        content {
          name  = env.key
          value = env.value
        }
      }

      dynamic "env" {
        for_each = local.secrets
        content {
          name = env.key
          value_source {
            secret_key_ref {
              secret  = google_secret_manager_secret.weldall[env.key].secret_id
              version = "latest"
            }
          }
        }
      }

      # The first start applies all migrations before the server listens:
      # up to 48 x 5 s = 4 minutes.
      startup_probe {
        http_get {
          path = "/.well-known/openid-configuration"
          port = 3000
        }
        period_seconds    = 5
        timeout_seconds   = 3
        failure_threshold = 48
      }

      liveness_probe {
        http_get {
          path = "/.well-known/openid-configuration"
          port = 3000
        }
        period_seconds    = 30
        timeout_seconds   = 5
        failure_threshold = 3
      }
    }

    # Sidecar: Cloud SQL Auth Proxy v2.
    containers {
      name  = "cloud-sql-proxy"
      image = "gcr.io/cloud-sql-connectors/cloud-sql-proxy:${var.sql_proxy_version}"
      args = [
        # Log in to PostgreSQL as the identity of the service account.
        "--auto-iam-authn",
        # PostgreSQL listener on 127.0.0.1:5432 (127.0.0.1 is the default --address).
        "--port=5432",
        # /startup and /liveness for the probes below.
        "--health-check",
        "--http-address=0.0.0.0",
        "--http-port=9090",
        # Recommended by the proxy for Cloud Run, where the CPU is throttled outside
        # of requests and a background certificate refresh may not run.
        "--lazy-refresh",
        # Log lines as Cloud Logging JSON.
        "--structured-logs",
        # Keep serving open connections for a while after SIGTERM, so that Weldall
        # does not lose its database first during a shutdown.
        "--max-sigterm-delay=10s",
        # On by default and needs roles/monitoring.metricWriter.
        "--enable-builtin-metrics=false",
        google_sql_database_instance.weldall.connection_name,
      ]

      startup_probe {
        http_get {
          path = "/startup"
          port = 9090
        }
        period_seconds    = 1
        timeout_seconds   = 1
        failure_threshold = 30
      }

      liveness_probe {
        http_get {
          path = "/liveness"
          port = 9090
        }
        period_seconds    = 30
        timeout_seconds   = 5
        failure_threshold = 3
      }
    }
  }

  depends_on = [
    google_project_iam_member.weldall_run,
    google_secret_manager_secret_iam_member.weldall_run,
  ]
}

# Browsers, the CLI and resource servers reach Weldall without a Google identity, also
# through the load balancer, which forwards requests without one.
resource "google_cloud_run_v2_service_iam_member" "weldall_public" {
  count = var.deploy_services ? 1 : 0

  project  = var.project
  location = var.region
  name     = google_cloud_run_v2_service.weldall[0].name
  role     = "roles/run.invoker"
  member   = "allUsers"
}

resource "google_cloud_run_v2_service" "discovery_proxy" {
  count = var.deploy_services && var.deploy_discovery_proxy ? 1 : 0

  project  = var.project
  name     = local.proxy_service_name
  location = var.region
  ingress  = "INGRESS_TRAFFIC_ALL"

  # Stateless; it can be destroyed and recreated at any time.
  deletion_protection = false

  template {
    service_account = google_service_account.discovery_proxy[0].email

    containers {
      image = "docker.io/seibertgroup/weldall-discovery-proxy:${var.proxy_version}"

      ports {
        container_port = 8080
      }

      # The issuer, also with an own domain: the proxy runs outside a VPC, so it cannot
      # reach the run.app URL once the Weldall service accepts only load balancer traffic.
      # nginx resolves this host name when it starts; with an own domain, deploy the
      # proxy only after the DNS record exists (see README).
      env {
        name  = "WELDALL_UPSTREAM"
        value = local.issuer_url
      }
    }
  }

  lifecycle {
    precondition {
      condition     = var.proxy_version != null
      error_message = "Set proxy_version when deploy_discovery_proxy is true."
    }
  }
}

resource "google_cloud_run_v2_service_iam_member" "discovery_proxy_public" {
  count = var.deploy_services && var.deploy_discovery_proxy ? 1 : 0

  project  = var.project
  location = var.region
  name     = google_cloud_run_v2_service.discovery_proxy[0].name
  role     = "roles/run.invoker"
  member   = "allUsers"
}
