resource "google_sql_database_instance" "weldall" {
  project          = var.project
  name             = var.instance_name
  region           = var.region
  database_version = "POSTGRES_16"

  deletion_protection = var.deletion_protection

  settings {
    # Required for the shared-core and db-custom machine types.
    edition = "ENTERPRISE"
    tier    = var.db_tier

    deletion_protection_enabled = var.deletion_protection

    # Off except for the few seconds in which scripts/grant-database.sh runs its GRANT.
    data_api_access = "DISALLOW_DATA_API"

    database_flags {
      # Log-in with IAM identities instead of passwords.
      name  = "cloudsql.iam_authentication"
      value = "on"
    }

    ip_configuration {
      # The Cloud SQL Auth Proxy connects to the public IP over TLS 1.3 on port 3307.
      # No authorized networks are needed or set.
      ipv4_enabled = true
    }

    backup_configuration {
      enabled                        = var.db_backups_enabled
      point_in_time_recovery_enabled = var.db_point_in_time_recovery
    }
  }

  # No root_password: the built-in user postgres never gets a password.

  depends_on = [google_project_service.this]
}

resource "google_sql_database" "weldall" {
  project  = var.project
  instance = google_sql_database_instance.weldall.name
  name     = local.database_name

  # Destroy order: the database before its user. After the grant and the migrations,
  # the user holds privileges in this database and owns its objects, and Cloud SQL
  # refuses to drop the user while the database exists ("role ... cannot be dropped
  # because some objects depend on it").
  depends_on = [google_sql_user.weldall_run]
}

# Database user of the service account weldall-run. Its name is the service account
# e-mail without ".gserviceaccount.com". It gets no database role; the one-time grant
# in scripts/grant-database.sh gives it exactly what the Prisma migrations need.
resource "google_sql_user" "weldall_run" {
  project  = var.project
  instance = google_sql_database_instance.weldall.name
  name     = trimsuffix(google_service_account.weldall_run.email, ".gserviceaccount.com")
  type     = "CLOUD_IAM_SERVICE_ACCOUNT"
}
