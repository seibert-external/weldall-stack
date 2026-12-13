# The model app: hands out short-lived model credentials and passes model calls through to
# Vertex AI and OpenAI-compatible providers.

locals {
  model_app_service = "model-app"
  # Cloud Run's deterministic URL: the issuer of the model app's own authorization server.
  model_app_url = "https://${local.model_app_service}-${module.server.project_number}.${var.region}.run.app"

  # Filled by scripts/part-keys.sh (run.sh prepare). The public halves are secrets too,
  # so that nobody copies them into terraform.tfvars.
  model_app_secrets = var.model_app ? {
    MODEL_APP_SIGNING_PRIVATE_JWK = "model-app-signing-jwk"
    MODEL_APP_SIGNING_PUBLIC_JWK  = "model-app-signing-public-jwk"
    MODEL_APP_CREDENTIAL_KEY      = "model-app-credential-key"
    WELDALL_MACHINE_PRIVATE_JWK   = "model-app-machine-jwk"
    WELDALL_MACHINE_PUBLIC_JWK    = "model-app-machine-public-jwk"
  } : {}

  # One API key per OpenAI-compatible provider; its value is added by hand.
  # Environment variable: MODEL_APP_PROVIDER_<ID>_API_KEY, upper case, "-" as "_".
  model_app_provider_keys = var.model_app ? {
    for p in var.model_providers : "MODEL_APP_PROVIDER_${upper(replace(p.id, "-", "_"))}_API_KEY" => "model-app-provider-${p.id}-api-key"
    if p.type == "openai"
  } : {}

  model_app_env = merge(
    {
      MODEL_APP_PUBLIC_ORIGIN        = local.model_app_url
      MODEL_APP_DOWNSTREAM_CLIENT_ID = "weldall-cli-at-model-app"
      MODEL_APP_SIGNING_KID          = "model-app-signing-1"
      MODEL_APP_PROVIDERS            = jsonencode(var.model_providers)
      WELDALL_ISSUER                 = module.server.issuer_url
      WELDALL_MACHINE_CLIENT_ID      = "model-app"
      WELDALL_MACHINE_KID            = "model-app-machine-1"
      # No password: the proxy logs in as the service account.
      MODEL_APP_DATABASE_URL = var.model_app ? "postgresql://${urlencode(google_sql_user.model_app[0].name)}@127.0.0.1:5432/model_app?sslmode=disable" : null
    },
    var.model_app_daily_token_limit == null ? {} : { MODEL_APP_DAILY_TOKEN_LIMIT = tostring(var.model_app_daily_token_limit) },
    length(var.model_app_daily_token_limits) == 0 ? {} : { MODEL_APP_DAILY_TOKEN_LIMITS = jsonencode(var.model_app_daily_token_limits) },
  )
}

resource "google_service_account" "model_app" {
  count = var.model_app ? 1 : 0

  project      = var.project
  account_id   = "model-app"
  display_name = "Weldall model app"

  depends_on = [google_project_service.this]
}

# Only what a model call needs. roles/aiplatform.user would also allow deploying and
# deleting models and endpoints.
resource "google_project_iam_custom_role" "model_app_predict" {
  count = var.model_app ? 1 : 0

  project     = var.project
  role_id     = "modelAppPredict"
  title       = "Model app predict"
  permissions = ["aiplatform.endpoints.predict"]

  depends_on = [google_project_service.this]
}

resource "google_project_iam_member" "model_app" {
  for_each = var.model_app ? {
    predict      = google_project_iam_custom_role.model_app_predict[0].name
    sql_client   = "roles/cloudsql.client"
    sql_instance = "roles/cloudsql.instanceUser"
  } : {}

  project = var.project
  role    = each.value
  member  = google_service_account.model_app[0].member
}

resource "google_secret_manager_secret" "model_app" {
  for_each = merge(local.model_app_secrets, local.model_app_provider_keys)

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

resource "google_secret_manager_secret_iam_member" "model_app" {
  for_each = merge(local.model_app_secrets, local.model_app_provider_keys)

  project   = var.project
  secret_id = google_secret_manager_secret.model_app[each.key].secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.model_app[0].member
}

resource "google_sql_user" "model_app" {
  count = var.model_app ? 1 : 0

  project  = var.project
  instance = local.parts_name
  name     = trimsuffix(google_service_account.model_app[0].email, ".gserviceaccount.com")
  type     = "CLOUD_IAM_SERVICE_ACCOUNT"
}

resource "google_sql_database" "model_app" {
  count = var.model_app ? 1 : 0

  project  = var.project
  instance = local.parts_name
  name     = "model_app"

  depends_on = [google_sql_user.model_app]
}

resource "google_cloud_run_v2_service" "model_app" {
  count = var.model_app && var.deploy_services ? 1 : 0

  project  = var.project
  name     = local.model_app_service
  location = var.region
  # The client calls it directly; the app checks every request itself.
  ingress = "INGRESS_TRAFFIC_ALL"

  deletion_protection = var.deletion_protection

  template {
    service_account                  = google_service_account.model_app[0].email
    max_instance_request_concurrency = var.model_app_concurrency
    # A long generation streams for minutes; Cloud Run would cut it at the timeout.
    timeout = "3600s"

    scaling {
      # From model app 0.2.0 on, instances share the replay check of DPoP proofs in the
      # database; before, it lived in process memory and allowed one instance only.
      min_instance_count = var.model_app_min_instances
      max_instance_count = var.model_app_max_instances
    }

    containers {
      name       = "model-app"
      image      = local.image_ref["model-app"]
      depends_on = ["cloud-sql-proxy"]

      ports {
        name           = "http1"
        container_port = 3003
      }

      resources {
        limits = {
          cpu    = "1"
          memory = "1Gi"
        }
        # CPU always allocated: the Vertex token is refreshed in the background after the
        # response that triggered the refresh has been sent.
        cpu_idle          = false
        startup_cpu_boost = true
      }

      dynamic "env" {
        for_each = local.model_app_env
        content {
          name  = env.key
          value = env.value
        }
      }

      dynamic "env" {
        for_each = merge(local.model_app_secrets, local.model_app_provider_keys)
        content {
          name = env.key
          value_source {
            secret_key_ref {
              secret  = google_secret_manager_secret.model_app[env.key].secret_id
              version = "latest"
            }
          }
        }
      }
    }

    containers {
      name  = "cloud-sql-proxy"
      image = "gcr.io/cloud-sql-connectors/cloud-sql-proxy:${var.sql_proxy_version}"
      # Flags and reasons as in ../weldall-server/run.tf.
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
        limits = {
          cpu    = "1000m"
          memory = "256Mi"
        }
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

  lifecycle {
    precondition {
      condition     = var.model_app_max_instances == 1 || tonumber(split(".", local.images["model-app"].version)[0]) > 0 || tonumber(split(".", local.images["model-app"].version)[1]) >= 2
      error_message = "model_app_max_instances above 1 needs model app 0.2.0 or newer; this stack version has an older one."
    }
  }

  # Upgrade order of the manifest: Weldall, then the registry.
  depends_on = [
    module.server,
    google_cloud_run_v2_service.registry,
    google_project_iam_member.model_app,
    google_secret_manager_secret_iam_member.model_app,
  ]
}

resource "google_cloud_run_v2_service_iam_member" "model_app_public" {
  count = var.model_app && var.deploy_services ? 1 : 0

  project  = var.project
  location = var.region
  name     = google_cloud_run_v2_service.model_app[0].name
  role     = "roles/run.invoker"
  member   = "allUsers"
}
