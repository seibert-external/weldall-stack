# Secret containers only. Terraform never sees a secret value: scripts/generate-secrets.sh
# generates the values locally and adds them as versions directly in Secret Manager.
resource "google_secret_manager_secret" "weldall" {
  for_each = local.secrets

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

resource "google_secret_manager_secret_iam_member" "weldall_run" {
  for_each = local.secrets

  project   = var.project
  secret_id = google_secret_manager_secret.weldall[each.key].secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.weldall_run.member
}
