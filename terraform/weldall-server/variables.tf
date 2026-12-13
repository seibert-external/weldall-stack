variable "project" {
  description = "ID of the Google Cloud project that hosts Weldall."
  type        = string
}

variable "region" {
  description = "Region of Cloud Run, Cloud SQL and the secret replicas. All three use the same region."
  type        = string
  default     = "europe-west3"
}

variable "deploy_services" {
  description = <<-EOT
    Deploy the Cloud Run services. Leave false for the first apply (stage 1): Cloud Run
    cannot start Weldall before the secrets have a version and before the database grant
    has run, and a Weldall start without the grant leaves a failed migration behind.
    Set it to true after scripts/generate-secrets.sh and scripts/grant-database.sh (stage 2)
    and keep it true from then on.
  EOT
  type        = bool
  default     = false
}

variable "weldall_version" {
  description = "Tag of docker.io/seibertgroup/weldall, a full X.Y.Z version. Moving tags such as latest or 0.9 are rejected."
  type        = string

  validation {
    condition     = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", var.weldall_version))
    error_message = "weldall_version must be a full X.Y.Z version such as 0.9.0, not latest or X.Y."
  }
}

variable "weldall_image" {
  description = "Image repository of Weldall, without tag. Override it with an Artifact Registry remote repository for Docker Hub (e.g. europe-west3-docker.pkg.dev/PROJECT/dockerhub/seibertgroup/weldall) if Cloud Run reports the tag as not found on mirror.gcr.io."
  type        = string
  default     = "docker.io/seibertgroup/weldall"
}

variable "weldall_digest" {
  description = "Digest (sha256:...) of the weldall_version image. When set, Cloud Run gets the image by digest instead of by tag."
  type        = string
  default     = null

  validation {
    condition     = var.weldall_digest == null || can(regex("^sha256:[0-9a-f]{64}$", var.weldall_digest))
    error_message = "weldall_digest must be sha256: followed by 64 hex digits."
  }
}

variable "min_instances" {
  description = "Instances Cloud Run keeps running for Weldall, 0 or 1. With 1, the first request after a quiet time skips the start-up and its migration check, at the cost of an instance that always runs."
  type        = number
  default     = 0

  validation {
    condition     = contains([0, 1], var.min_instances)
    error_message = "min_instances must be 0 or 1: Weldall runs as exactly one instance."
  }
}

variable "memory" {
  description = "Memory of the Weldall container, e.g. 512Mi or 1Gi."
  type        = string
  default     = "512Mi"
}

variable "sql_proxy_version" {
  description = "Tag of gcr.io/cloud-sql-connectors/cloud-sql-proxy (v2), a full X.Y.Z version."
  type        = string
  default     = "2.28.0"

  validation {
    condition     = can(regex("^2\\.[0-9]+\\.[0-9]+$", var.sql_proxy_version))
    error_message = "sql_proxy_version must be a full 2.Y.Z version of the Cloud SQL Auth Proxy v2."
  }
}

variable "deploy_discovery_proxy" {
  description = "Also deploy the Weldall discovery proxy as a second Cloud Run service. Only needed when resource servers cannot reach Weldall directly."
  type        = bool
  default     = false
}

variable "proxy_version" {
  description = "Tag of docker.io/seibertgroup/weldall-discovery-proxy, a full X.Y.Z version. Required when deploy_discovery_proxy is true."
  type        = string
  default     = null

  validation {
    condition     = var.proxy_version == null || can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", var.proxy_version))
    error_message = "proxy_version must be a full X.Y.Z version such as 0.1.1, not latest or X.Y."
  }
}

variable "domain" {
  description = <<-EOT
    Own domain of Weldall, e.g. weldall.example.com (host name only, no scheme). When set,
    the module creates a global external Application Load Balancer with a fixed IPv4
    address and a Google-managed certificate for this domain, sets WELDALL_ISSUER to
    https://DOMAIN, points the discovery proxy at it, and lets the Weldall service accept
    traffic only through the load balancer. When null, Weldall runs at its run.app URL.
    Decide before the first start: the issuer is part of the callback URL registered at the
    identity provider and of every issued token, so changing it later is not a small change.
  EOT
  type        = string
  default     = null

  validation {
    condition     = var.domain == null || can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}$", var.domain))
    error_message = "domain must be a lower-case host name such as weldall.example.com, without scheme, port, path or trailing dot."
  }
}

variable "instance_name" {
  description = "Name of the Cloud SQL instance."
  type        = string
  default     = "weldall-db"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,96}[a-z0-9]$", var.instance_name))
    error_message = "instance_name must start with a letter and contain only lower-case letters, digits and hyphens."
  }
}

variable "db_tier" {
  description = "Cloud SQL machine type. db-f1-micro is shared-core, not covered by the SLA, and only for tests; use a dedicated-core type such as db-custom-1-3840 in production."
  type        = string
  default     = "db-custom-1-3840"
}

variable "db_backups_enabled" {
  description = "Automated daily backups of the Cloud SQL instance. Upgrades and rollbacks rely on backups."
  type        = bool
  default     = true
}

variable "db_point_in_time_recovery" {
  description = "Point-in-time recovery (write-ahead log retention) for the Cloud SQL instance."
  type        = bool
  default     = false
}

variable "deletion_protection" {
  description = "Protect the Cloud SQL instance (in Terraform and in the Cloud SQL API) and the Weldall Cloud Run service against deletion. Turn off only for environments you intend to destroy."
  type        = bool
  default     = true
}

variable "sql_data_access_logs" {
  description = <<-EOT
    Enable Data Access audit logs (DATA_WRITE) for Cloud SQL in the project. Needed to prove
    afterwards who ran the one-time database grant: ExecuteSql and the creation and deletion
    of database users are logged only as Data Access logs, which are off by default. This
    resource manages the project's whole audit configuration for cloudsql.googleapis.com.
  EOT
  type        = bool
  default     = false
}

variable "install" {
  description = <<-EOT
    First installation without the browser form (Weldall 0.13.0 or newer). The client secret
    goes into the secret weldall-install-oidc-client-secret by hand before the first start.
    Set back to null after the installation: this removes the variables and the secret.
  EOT
  type = object({
    admin_email           = string
    oidc_issuer           = string
    oidc_client_id        = string
    allowed_email_domains = optional(list(string), [])
  })
  default = null
}
