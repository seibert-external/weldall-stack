resource "google_service_account" "weldall_run" {
  project      = var.project
  account_id   = "weldall-run"
  display_name = "Weldall on Cloud Run"

  depends_on = [google_project_service.this]
}

# cloudsql.client: connect through the Cloud SQL Auth Proxy (cloudsql.instances.connect).
# cloudsql.instanceUser: log in to the database with IAM (cloudsql.instances.login).
resource "google_project_iam_member" "weldall_run" {
  for_each = toset([
    "roles/cloudsql.client",
    "roles/cloudsql.instanceUser",
  ])

  project = var.project
  role    = each.value
  member  = google_service_account.weldall_run.member
}

# The discovery proxy needs no Google Cloud permission; it runs under its own
# account so that it does not inherit the default compute service account.
resource "google_service_account" "discovery_proxy" {
  count = var.deploy_discovery_proxy ? 1 : 0

  project      = var.project
  account_id   = "weldall-proxy-run"
  display_name = "Weldall discovery proxy on Cloud Run"

  depends_on = [google_project_service.this]
}

# Data Access audit logs for Cloud SQL. DATA_WRITE covers
# cloudsql.instances.executeSql, cloudsql.users.create and cloudsql.users.delete,
# i.e. everything scripts/grant-database.sh does inside the instance.
resource "google_project_iam_audit_config" "cloudsql" {
  count = var.sql_data_access_logs ? 1 : 0

  project = var.project
  service = "cloudsql.googleapis.com"

  audit_log_config {
    log_type = "DATA_WRITE"
  }
}
