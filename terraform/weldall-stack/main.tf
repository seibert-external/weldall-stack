# Weldall with its parts on Google Cloud: the server (module ../weldall-server), the
# registry, the model app and artifacts, each with its own service account, database and
# secrets.
# Images come by digest from one manifest in ../../manifest.

locals {
  manifest = yamldecode(file("${path.module}/${var.manifest_directory}/${var.stack_version}.yaml"))

  # Docker Hub images through the remote repository below: Cloud Run's own Docker Hub
  # mirror does not always find new tags (../weldall-server/README.md, Troubleshooting).
  image_prefix = "${var.region}-docker.pkg.dev/${var.project}/${google_artifact_registry_repository.dockerhub.repository_id}/seibertgroup"
  images = {
    for part, image in local.manifest.images : part => {
      repository = "${local.image_prefix}/${basename(image.image)}"
      version    = image.version
      digest     = lookup(var.digest_overrides, part, image.digest)
    }
  }
  image_ref = { for part, image in local.images : part => "${image.repository}@${image.digest}" }

  # The instance of the parts' databases: Weldall's, or a second one.
  separate   = var.separate_parts_instance && (var.registry || var.model_app || var.artifacts)
  parts_name = local.separate ? google_sql_database_instance.parts[0].name : module.server.instance_name
  parts_conn = local.separate ? google_sql_database_instance.parts[0].connection_name : module.server.instance_connection_name
}

# The APIs the parts need. ../weldall-server enables most of them as well; listing them
# here lets the parts' resources wait for them in a new project.
resource "google_project_service" "this" {
  for_each = toset(concat(
    [
      "artifactregistry.googleapis.com",
      "iam.googleapis.com",
      "run.googleapis.com",
      "secretmanager.googleapis.com",
      "sqladmin.googleapis.com",
    ],
    var.model_app ? ["aiplatform.googleapis.com"] : [],
  ))

  project = var.project
  service = each.value

  disable_on_destroy = false
}

resource "google_artifact_registry_repository" "dockerhub" {
  project       = var.project
  location      = var.region
  repository_id = "dockerhub"
  format        = "DOCKER"
  mode          = "REMOTE_REPOSITORY"

  remote_repository_config {
    docker_repository {
      public_repository = "DOCKER_HUB"
    }
  }

  depends_on = [google_project_service.this]
}

module "server" {
  source = "../weldall-server"

  project                = var.project
  region                 = var.region
  deploy_services        = var.deploy_services
  weldall_image          = local.images.weldall.repository
  weldall_version        = local.images.weldall.version
  weldall_digest         = local.images.weldall.digest
  min_instances          = var.weldall_min_instances
  memory                 = var.weldall_memory
  sql_proxy_version      = var.sql_proxy_version
  deploy_discovery_proxy = var.deploy_discovery_proxy
  proxy_version          = var.proxy_version
  instance_name          = var.instance_name
  db_tier                = var.db_tier
  deletion_protection    = var.deletion_protection
  sql_data_access_logs   = var.sql_data_access_logs
  domain                 = var.domain
  install                = var.install
}

# Second instance for the parts, with the settings of Weldall's
# (../weldall-server/database.tf).
resource "google_sql_database_instance" "parts" {
  count = local.separate ? 1 : 0

  project          = var.project
  name             = "${var.instance_name}-parts"
  region           = var.region
  database_version = "POSTGRES_16"

  deletion_protection = var.deletion_protection

  settings {
    edition = "ENTERPRISE"
    tier    = var.db_tier

    deletion_protection_enabled = var.deletion_protection

    data_api_access = "DISALLOW_DATA_API"

    database_flags {
      name  = "cloudsql.iam_authentication"
      value = "on"
    }

    ip_configuration {
      ipv4_enabled = true
    }

    backup_configuration {
      enabled                        = true
      point_in_time_recovery_enabled = false
    }
  }

  depends_on = [google_project_service.this]
}
