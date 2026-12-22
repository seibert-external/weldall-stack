# Artifacts: pages, boards and presentations that people and their agents publish and share.
# Two services from one image and one database. weldall-artifacts is the web app and the agent
# API. weldall-artifacts-render shows what people upload, on an origin of its own; it holds
# neither the keys nor the logins, and may only read what it shows.

locals {
  artifacts_deployed = var.artifacts && var.deploy_services && var.artifacts_deploy_services

  # Cloud Run's deterministic URLs, known before the first deployment. Each service needs both.
  artifacts_url        = "https://weldall-artifacts-${module.server.project_number}.${var.region}.run.app"
  artifacts_render_url = "https://weldall-artifacts-render-${module.server.project_number}.${var.region}.run.app"

  artifacts_accounts = var.artifacts ? { main = "artifacts-run", render = "artifacts-render-run" } : {}

  # Filled by scripts/part-keys.sh (run.sh prepare), except the client secret of the login
  # app, which is added by hand.
  artifacts_secrets = var.artifacts ? {
    ARTIFACTS_SIGNING_PRIVATE_JWK = "artifacts-signing-private-jwk"
    ARTIFACTS_SIGNING_PUBLIC_JWK  = "artifacts-signing-public-jwk"
    WELDALL_MACHINE_PRIVATE_JWK   = "artifacts-machine-private-jwk"
    WELDALL_MACHINE_PUBLIC_JWK    = "artifacts-machine-public-jwk"
    ARTIFACTS_VIEW_TOKEN_SECRET   = "artifacts-view-token-secret"
    ARTIFACTS_LOG_SUBJECT_KEY     = "artifacts-log-subject-key"
    # Encrypts the webhooks in the database. Not named after the database: verify.sh takes
    # such a secret for a database URL.
    ARTIFACTS_DATABASE_KEY       = "artifacts-encryption-key"
    ARTIFACTS_OIDC_CLIENT_SECRET = "artifacts-oidc-client-secret"
  } : {}

  artifacts_env = var.artifacts ? merge(
    {
      ARTIFACTS_ROLE                 = "main"
      ARTIFACTS_PUBLIC_ORIGIN        = local.artifacts_url
      ARTIFACTS_RENDER_ORIGIN        = local.artifacts_render_url
      ARTIFACTS_DOWNSTREAM_CLIENT_ID = "weldall-cli-at-artifacts"
      ARTIFACTS_SIGNING_KID          = "artifacts-signing-1"
      ARTIFACTS_DEFAULT_LOCALE       = var.artifacts_default_locale
      ARTIFACTS_OIDC_ISSUER          = var.artifacts_oidc.issuer
      ARTIFACTS_OIDC_CLIENT_ID       = var.artifacts_oidc.client_id
      # Weldall decides who may share widely in the browser too, not only for agents.
      ARTIFACTS_GOVERNANCE = "scopes"
      # Trust whoever connects: only Cloud Run's front end does. It appends the client to
      # X-Forwarded-For, and artifacts limits requests by that last entry.
      ARTIFACTS_TRUSTED_PROXY_ADDRESSES = "0.0.0.0/0,::/0"
      WELDALL_ISSUER                    = module.server.issuer_url
      WELDALL_MACHINE_CLIENT_ID         = "artifacts-machine"
      WELDALL_MACHINE_KID               = "artifacts-machine-1"
      # No password: the proxy logs in as the service account.
      ARTIFACTS_DATABASE_URL = "postgresql://${urlencode(google_sql_user.artifacts["main"].name)}@127.0.0.1:5432/artifacts?sslmode=disable"
      # After its migrations, main lets this user read what the render service shows.
      ARTIFACTS_RENDER_DATABASE_USER = google_sql_user.artifacts["render"].name
    },
    length(var.artifacts_oidc.allowed_email_domains) == 0 ? {} : { ARTIFACTS_ALLOWED_EMAIL_DOMAINS = join(",", var.artifacts_oidc.allowed_email_domains) },
    var.artifacts_oidc.display_name == null ? {} : { ARTIFACTS_OIDC_DISPLAY_NAME = var.artifacts_oidc.display_name },
    var.artifacts_time_zone == null ? {} : { ARTIFACTS_TIME_ZONE = var.artifacts_time_zone },
    var.artifacts_retention_days == null ? {} : { ARTIFACTS_RETENTION_DAYS = tostring(var.artifacts_retention_days) },
  ) : {}

  artifacts_render_env = var.artifacts ? {
    ARTIFACTS_ROLE               = "render"
    ARTIFACTS_PUBLIC_ORIGIN      = local.artifacts_url
    ARTIFACTS_RENDER_ORIGIN      = local.artifacts_render_url
    ARTIFACTS_DATABASE_POOL_SIZE = "2"
    ARTIFACTS_DATABASE_URL       = "postgresql://${urlencode(google_sql_user.artifacts["render"].name)}@127.0.0.1:5432/artifacts?sslmode=disable"
  } : {}

  # Flags and reasons as in ../weldall-server/run.tf.
  artifacts_sql_proxy_args = [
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
}

resource "google_service_account" "artifacts" {
  for_each = local.artifacts_accounts

  project      = var.project
  account_id   = each.value
  display_name = "Weldall Artifacts on Cloud Run (${each.key})"

  depends_on = [google_project_service.this]
}

resource "google_project_iam_member" "artifacts" {
  for_each = {
    for pair in setproduct(keys(local.artifacts_accounts), ["client", "instanceUser"]) : join("-", pair) => pair
  }

  project = var.project
  role    = "roles/cloudsql.${each.value[1]}"
  member  = google_service_account.artifacts[each.value[0]].member
}

# IAM users get no database role by default; render must not have one.
resource "google_sql_user" "artifacts" {
  for_each = local.artifacts_accounts

  project  = var.project
  instance = local.parts_name
  name     = trimsuffix(google_service_account.artifacts[each.key].email, ".gserviceaccount.com")
  type     = "CLOUD_IAM_SERVICE_ACCOUNT"
}

resource "google_sql_database" "artifacts" {
  count = var.artifacts ? 1 : 0

  project  = var.project
  instance = local.parts_name
  name     = "artifacts"

  # Destroy order: Cloud SQL refuses to drop the user while it owns objects in the database.
  depends_on = [google_sql_user.artifacts]
}

# Containers only; Terraform never sees a value.
resource "google_secret_manager_secret" "artifacts" {
  for_each = local.artifacts_secrets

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

resource "google_secret_manager_secret_iam_member" "artifacts" {
  for_each = local.artifacts_secrets

  project   = var.project
  secret_id = google_secret_manager_secret.artifacts[each.key].secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.artifacts["main"].member
}

# The only secret the render service may read: main signs its view tokens with it.
resource "google_secret_manager_secret_iam_member" "artifacts_render" {
  count = var.artifacts ? 1 : 0

  project   = var.project
  secret_id = google_secret_manager_secret.artifacts["ARTIFACTS_VIEW_TOKEN_SECRET"].secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.artifacts["render"].member
}

resource "google_cloud_run_v2_service" "artifacts" {
  count = local.artifacts_deployed ? 1 : 0

  project  = var.project
  name     = "weldall-artifacts"
  location = var.region
  ingress  = "INGRESS_TRAFFIC_ALL"

  deletion_protection = var.deletion_protection

  template {
    service_account = google_service_account.artifacts["main"].email
    # Every open page holds a WebSocket. Cloud Run counts it as a running request: it ends it
    # at the timeout (the page connects again) and refuses more than the concurrency. Both are
    # Cloud Run's maximum.
    timeout                          = "3600s"
    max_instance_request_concurrency = 1000

    scaling {
      # Exactly one: live connections and rate limits are kept in process memory. It always
      # runs, because its timers and its retention job do.
      min_instance_count = 1
      max_instance_count = 1
    }

    containers {
      name       = "artifacts"
      image      = local.image_ref["artifacts"]
      depends_on = ["cloud-sql-proxy"]

      ports {
        container_port = 8790
      }

      resources {
        limits = {
          cpu    = "1"
          memory = "2Gi"
        }
        cpu_idle          = false
        startup_cpu_boost = true
      }

      dynamic "env" {
        for_each = local.artifacts_env
        content {
          name  = env.key
          value = env.value
        }
      }

      dynamic "env" {
        for_each = local.artifacts_secrets
        content {
          name = env.key
          value_source {
            secret_key_ref {
              secret  = google_secret_manager_secret.artifacts[env.key].secret_id
              version = "latest"
            }
          }
        }
      }

      # Artifacts migrates its database before it listens; /readyz also asks the database.
      startup_probe {
        http_get {
          path = "/readyz"
          port = 8790
        }
        period_seconds    = 5
        timeout_seconds   = 3
        failure_threshold = 24
      }

      liveness_probe {
        http_get {
          path = "/health"
          port = 8790
        }
        period_seconds    = 30
        timeout_seconds   = 5
        failure_threshold = 3
      }
    }

    containers {
      name  = "cloud-sql-proxy"
      image = "gcr.io/cloud-sql-connectors/cloud-sql-proxy:${var.sql_proxy_version}"
      args  = local.artifacts_sql_proxy_args

      resources {
        cpu_idle = false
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
    }
  }

  # Upgrade order of the manifest: Weldall, the registry, the model app, then artifacts.
  depends_on = [
    module.server,
    google_cloud_run_v2_service.registry,
    google_cloud_run_v2_service.model_app,
    # Destroy order as well: while deletion_protection keeps the service, the database stays.
    google_sql_database.artifacts,
    google_project_iam_member.artifacts,
    google_secret_manager_secret_iam_member.artifacts,
  ]
}

resource "google_cloud_run_v2_service" "artifacts_render" {
  count = local.artifacts_deployed ? 1 : 0

  project  = var.project
  name     = "weldall-artifacts-render"
  location = var.region
  ingress  = "INGRESS_TRAFFIC_ALL"

  deletion_protection = var.deletion_protection

  template {
    service_account = google_service_account.artifacts["render"].email

    scaling {
      min_instance_count = 0
      max_instance_count = 4
    }

    containers {
      name       = "artifacts"
      image      = local.image_ref["artifacts"]
      depends_on = ["cloud-sql-proxy"]

      ports {
        container_port = 8790
      }

      resources {
        limits = {
          cpu    = "1"
          memory = "1Gi"
        }
        # CPU only during requests: this role has no background jobs.
        cpu_idle          = true
        startup_cpu_boost = true
      }

      dynamic "env" {
        for_each = local.artifacts_render_env
        content {
          name  = env.key
          value = env.value
        }
      }

      env {
        name = "ARTIFACTS_VIEW_TOKEN_SECRET"
        value_source {
          secret_key_ref {
            secret  = google_secret_manager_secret.artifacts["ARTIFACTS_VIEW_TOKEN_SECRET"].secret_id
            version = "latest"
          }
        }
      }

      # /readyz answers only once this service may read its tables.
      startup_probe {
        http_get {
          path = "/readyz"
          port = 8790
        }
        period_seconds    = 5
        timeout_seconds   = 3
        failure_threshold = 24
      }

      liveness_probe {
        http_get {
          path = "/health"
          port = 8790
        }
        period_seconds    = 30
        timeout_seconds   = 5
        failure_threshold = 3
      }
    }

    containers {
      name  = "cloud-sql-proxy"
      image = "gcr.io/cloud-sql-connectors/cloud-sql-proxy:${var.sql_proxy_version}"
      args  = local.artifacts_sql_proxy_args

      resources {
        cpu_idle = true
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
    }
  }

  # Main first: it migrates the database and grants this service its rights.
  depends_on = [
    google_cloud_run_v2_service.artifacts,
    google_secret_manager_secret_iam_member.artifacts_render,
  ]
}

# Browsers, Weldall, the CLI and the client reach both services without a Google identity;
# artifacts checks its own sessions and Weldall's tokens itself.
resource "google_cloud_run_v2_service_iam_member" "artifacts_public" {
  for_each = local.artifacts_deployed ? {
    main   = google_cloud_run_v2_service.artifacts[0].name
    render = google_cloud_run_v2_service.artifacts_render[0].name
  } : {}

  project  = var.project
  location = var.region
  name     = each.value
  role     = "roles/run.invoker"
  member   = "allUsers"
}
