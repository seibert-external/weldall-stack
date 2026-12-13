# The registry: stores the agents (and with a GitHub App the apps) people share.

locals {
  registry_service = "weldall-registry"
  # Cloud Run's deterministic URL, known before the first deployment.
  registry_url = "https://${local.registry_service}-${module.server.project_number}.${var.region}.run.app"

  # Filled by scripts/part-keys.sh (run.sh prepare).
  registry_key_secrets = {
    REGISTRY_SIGNING_PRIVATE_JWK = "registry-signing-private-jwk"
    REGISTRY_SIGNING_PUBLIC_JWK  = "registry-signing-public-jwk"
    WELDALL_MACHINE_PRIVATE_JWK  = "registry-machine-private-jwk"
    WELDALL_MACHINE_PUBLIC_JWK   = "registry-machine-public-jwk"
  }
  # Only with a GitHub App. The script fills the credential key; the App's key is added by hand.
  registry_github_secrets = var.registry_github == null ? {} : {
    REGISTRY_GIT_CREDENTIAL_KEY = "registry-git-credential-key"
    REGISTRY_GITHUB_PRIVATE_KEY = "registry-github-private-key"
  }
  registry_secrets = var.registry ? merge(local.registry_key_secrets, local.registry_github_secrets) : {}

  registry_env = merge(
    {
      REGISTRY_PUBLIC_ORIGIN        = local.registry_url
      REGISTRY_DOWNSTREAM_CLIENT_ID = "weldall-cli-at-registry"
      REGISTRY_SIGNING_KID          = "registry-signing-1"
      WELDALL_ISSUER                = module.server.issuer_url
      WELDALL_MACHINE_CLIENT_ID     = "registry-machine"
      WELDALL_MACHINE_KID           = "registry-machine-1"
      # No password: the proxy logs in as registry-run. "@" in the user name is percent-encoded.
      REGISTRY_DATABASE_URL = var.registry ? "postgresql://${urlencode(google_sql_user.registry[0].name)}@127.0.0.1:5432/registry?sslmode=disable" : null
    },
    var.registry_github == null ? {} : {
      REGISTRY_GITHUB_APP_ID          = var.registry_github.app_id
      REGISTRY_GITHUB_INSTALLATION_ID = var.registry_github.installation_id
      REGISTRY_GITHUB_ORGANIZATION    = var.registry_github.organization
      REGISTRY_APP_TEMPLATES          = join(",", [for name, repo in var.registry_github.templates : "${name}=${repo}"])
    },
    try(var.registry_github.reviewer_team, null) == null ? {} : { REGISTRY_GITHUB_REVIEWER_TEAM = var.registry_github.reviewer_team },
    var.registry_reverification_days == null ? {} : { REGISTRY_REVERIFICATION_DAYS = tostring(var.registry_reverification_days) },
  )
}

resource "google_service_account" "registry" {
  count = var.registry ? 1 : 0

  project      = var.project
  account_id   = "registry-run"
  display_name = "Weldall registry on Cloud Run"

  depends_on = [google_project_service.this]
}

resource "google_project_iam_member" "registry" {
  for_each = var.registry ? toset(["roles/cloudsql.client", "roles/cloudsql.instanceUser"]) : toset([])

  project = var.project
  role    = each.value
  member  = google_service_account.registry[0].member
}

resource "google_sql_user" "registry" {
  count = var.registry ? 1 : 0

  project  = var.project
  instance = local.parts_name
  name     = trimsuffix(google_service_account.registry[0].email, ".gserviceaccount.com")
  type     = "CLOUD_IAM_SERVICE_ACCOUNT"
}

resource "google_sql_database" "registry" {
  count = var.registry ? 1 : 0

  project  = var.project
  instance = local.parts_name
  name     = "registry"

  # Destroy order: Cloud SQL refuses to drop the user while it owns objects in the database.
  depends_on = [google_sql_user.registry]
}

# Containers only; Terraform never sees a value.
resource "google_secret_manager_secret" "registry" {
  for_each = local.registry_secrets

  project   = var.project
  secret_id = each.value

  replication {
    user_managed {
      replicas {
        location = var.region
      }
    }
  }

  depends_on = [google_project_service.this]
}

resource "google_secret_manager_secret_iam_member" "registry" {
  for_each = local.registry_secrets

  project   = var.project
  secret_id = google_secret_manager_secret.registry[each.key].secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.registry[0].member
}

resource "google_cloud_run_v2_service" "registry" {
  count = var.registry && var.deploy_services ? 1 : 0

  project  = var.project
  name     = local.registry_service
  location = var.region
  ingress  = "INGRESS_TRAFFIC_ALL"

  deletion_protection = var.deletion_protection

  template {
    service_account = google_service_account.registry[0].email
    # A git transfer may take up to 280 s.
    timeout = "300s"

    scaling {
      # At most one: the registry keeps its limits and replay protection in process memory.
      # With a GitHub App it scans GitHub in the background, so one instance always runs.
      min_instance_count = var.registry_github == null ? 0 : 1
      max_instance_count = 1
    }

    containers {
      name       = "registry"
      image      = local.image_ref.registry
      depends_on = ["cloud-sql-proxy"]

      ports {
        container_port = 3003
      }

      resources {
        # With a GitHub App, CPU also between requests, for the background scan.
        cpu_idle = var.registry_github == null
      }

      dynamic "env" {
        for_each = local.registry_env
        content {
          name  = env.key
          value = env.value
        }
      }

      dynamic "env" {
        for_each = local.registry_secrets
        content {
          name = env.key
          value_source {
            secret_key_ref {
              secret  = google_secret_manager_secret.registry[env.key].secret_id
              version = "latest"
            }
          }
        }
      }

      # The registry migrates its database before it listens.
      startup_probe {
        http_get {
          path = "/health"
          port = 3003
        }
        period_seconds    = 5
        timeout_seconds   = 3
        failure_threshold = 24
      }

      liveness_probe {
        http_get {
          path = "/health"
          port = 3003
        }
        period_seconds    = 30
        timeout_seconds   = 5
        failure_threshold = 3
      }
    }

    # Flags and reasons as in ../weldall-server/run.tf.
    containers {
      name  = "cloud-sql-proxy"
      image = "gcr.io/cloud-sql-connectors/cloud-sql-proxy:${var.sql_proxy_version}"
      args = [
        "--auto-iam-authn",
        "--port=5432",
        "--health-check",
        "--http-address=0.0.0.0",
        "--http-port=9090",
        "--lazy-refresh",
        "--structured-logs",
        "--max-sigterm-delay=10s",
        "--enable-builtin-metrics=false",
        local.parts_conn,
      ]

      resources {
        cpu_idle = var.registry_github == null
      }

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

  # Upgrade order of the manifest: Weldall's new revision is ready first.
  depends_on = [
    module.server,
    google_project_iam_member.registry,
    google_secret_manager_secret_iam_member.registry,
  ]
}

# Weldall, the CLI, the client and git reach the registry without a Google identity; the
# registry checks their Weldall tokens itself.
resource "google_cloud_run_v2_service_iam_member" "registry_public" {
  count = var.registry && var.deploy_services ? 1 : 0

  project  = var.project
  name     = google_cloud_run_v2_service.registry[0].name
  location = var.region
  role     = "roles/run.invoker"
  member   = "allUsers"
}
