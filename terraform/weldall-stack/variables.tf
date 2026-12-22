variable "project" {
  description = "Google Cloud project for Weldall and its parts."
  type        = string
}

variable "region" {
  description = "Region of Cloud Run, Cloud SQL, the secrets and the image repository."
  type        = string
  default     = "europe-west3"
}

variable "stack_version" {
  description = "Stack version, the name of a file in manifest/ without .yaml. Its images and digests are deployed."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{4}\\.[0-9]{1,2}\\.[0-9]+$", var.stack_version))
    error_message = "stack_version must look like 2026.12.1."
  }
}

variable "manifest_directory" {
  description = "Directory of the manifests, relative to this module. Only the module's tests change it."
  type        = string
  default     = "../../manifest"
}

variable "digest_overrides" {
  description = "Digests that replace the manifest's, by part (weldall, registry, model-app, artifacts), for a fix that is not in a stack version yet. The manifest then no longer describes what runs."
  type        = map(string)
  default     = {}

  validation {
    condition     = alltrue([for part, digest in var.digest_overrides : contains(["weldall", "registry", "model-app", "artifacts"], part) && can(regex("^sha256:[0-9a-f]{64}$", digest))])
    error_message = "digest_overrides takes the keys weldall, registry, model-app and artifacts, each with sha256: and 64 hex digits."
  }
}

variable "deploy_services" {
  description = "Stage switch. false: everything except the Cloud Run services. true after run.sh prepare (keys and database grants)."
  type        = bool
  default     = false
}

variable "deletion_protection" {
  description = "Protect the Cloud SQL instances, the services and the load balancer address against deletion."
  type        = bool
  default     = true
}

# --- Weldall server, passed to ../weldall-server ---

variable "domain" {
  description = "Own domain of Weldall, or null for its run.app URL. See ../weldall-server/README.md."
  type        = string
  default     = null
}

variable "install" {
  description = "First installation without the browser form, see the variable of the same name in ../weldall-server."
  type = object({
    admin_email           = string
    oidc_issuer           = string
    oidc_client_id        = string
    allowed_email_domains = optional(list(string), [])
  })
  default = null
}

variable "deploy_discovery_proxy" {
  description = "Deploy Weldall's discovery proxy, see ../weldall-server."
  type        = bool
  default     = false
}

variable "proxy_version" {
  description = "Version of the discovery proxy image, needed with deploy_discovery_proxy."
  type        = string
  default     = null
}

variable "sql_proxy_version" {
  description = "Tag of gcr.io/cloud-sql-connectors/cloud-sql-proxy (v2), for every service."
  type        = string
  default     = "2.28.0"
}

variable "weldall_min_instances" {
  description = "Instances Cloud Run keeps running for Weldall, 0 or 1."
  type        = number
  default     = 0
}

variable "weldall_memory" {
  description = "Memory of the Weldall container."
  type        = string
  default     = "512Mi"
}

variable "sql_data_access_logs" {
  description = "Write database logins and the grants to the Data Access audit log, see ../weldall-server."
  type        = bool
  default     = false
}

# --- Database ---

variable "instance_name" {
  description = "Cloud SQL instance of Weldall."
  type        = string
  default     = "weldall-db"
}

variable "db_tier" {
  description = "Cloud SQL machine type of every instance; db-f1-micro only for tests."
  type        = string
  default     = "db-custom-1-3840"
}

variable "separate_parts_instance" {
  description = <<-EOT
    false: the parts get their databases on Weldall's instance. true: they share a second
    instance, INSTANCE_NAME-parts, so restoring Weldall's backup does not reset them.
    The second instance costs as much as the first (about 56 EUR a month for db-custom-1-3840).
  EOT
  type        = bool
  default     = false
}

# --- Registry ---

variable "registry" {
  description = "Deploy the registry."
  type        = bool
  default     = true
}

variable "registry_github" {
  description = "GitHub App, organization, optional reviewer team (slug) and app templates (name => owner/repository). Null runs the registry with agents only."
  type = object({
    app_id          = string
    installation_id = string
    organization    = string
    reviewer_team   = optional(string)
    templates       = map(string)
  })
  default = null
}

variable "registry_scopes" {
  description = "Further scopes on the registry's resource in the generated registry.yml, such as the scopes people share agents with. Declare them in your own Weldall configuration."
  type        = list(string)
  default     = []
}

variable "registry_reverification_days" {
  description = "Days after which owners confirm an agent or app again (15 to 3650). Null: nothing expires."
  type        = number
  default     = null

  validation {
    condition     = var.registry_reverification_days == null || try(floor(var.registry_reverification_days) == var.registry_reverification_days && var.registry_reverification_days >= 15 && var.registry_reverification_days <= 3650, false)
    error_message = "registry_reverification_days must be a whole number from 15 to 3650."
  }
}

# --- Model app ---

variable "model_app" {
  description = "Deploy the model app. Needs model_providers."
  type        = bool
  default     = true
}

variable "model_providers" {
  description = "Providers and models of the model app, in its JSON format written as HCL (see ../weldall/terraform.tfvars.example)."
  type        = any
  default     = []

  validation {
    condition     = alltrue([for p in var.model_providers : can(regex("^[a-z][a-z0-9-]{0,31}$", p.id))])
    error_message = "Each provider id must be lower case letters, digits and -, starting with a letter."
  }

  validation {
    condition     = !var.model_app || length(var.model_providers) > 0
    error_message = "The model app needs at least one provider in model_providers."
  }
}

variable "model_app_daily_token_limit" {
  description = "Most input and output tokens one person may use per UTC day; null for no limit."
  type        = number
  default     = null

  validation {
    condition     = var.model_app_daily_token_limit == null ? true : var.model_app_daily_token_limit >= 1 && floor(var.model_app_daily_token_limit) == var.model_app_daily_token_limit
    error_message = "model_app_daily_token_limit must be a whole number of at least 1, or null."
  }
}

variable "model_app_daily_token_limits" {
  description = "Daily token limits by Weldall scope, for example { \"model-app:heavy\" = 2000000 }. A person gets the highest limit that applies."
  type        = map(number)
  default     = {}

  validation {
    condition     = length(var.model_app_daily_token_limits) <= 20 && alltrue([for scope, limit in var.model_app_daily_token_limits : can(regex("^[a-z][a-z0-9._-]*:[a-z][a-z0-9._-]*$", scope)) && limit >= 1 && floor(limit) == limit])
    error_message = "model_app_daily_token_limits takes up to 20 scope keys, each with a whole number of at least 1."
  }
}

variable "model_app_scopes" {
  description = "Further scopes on the model app's resource in the generated model-app.yml, such as the scope of a model that only some people get. Declare them in your own Weldall configuration."
  type        = list(string)
  default     = []
}

variable "model_app_min_instances" {
  description = "Instances Cloud Run keeps running for the model app. 1 spares the first call after a quiet time the start."
  type        = number
  default     = 0

  validation {
    condition     = var.model_app_min_instances >= 0 && floor(var.model_app_min_instances) == var.model_app_min_instances
    error_message = "model_app_min_instances must be a whole number of at least 0."
  }
}

variable "model_app_max_instances" {
  description = "Most model app instances Cloud Run starts. More than 1 needs model app 0.2.0 or newer, and max x 4 database connections must fit the instance (README, Runtime)."
  type        = number
  default     = 1

  validation {
    condition     = var.model_app_max_instances >= 1 && var.model_app_max_instances >= var.model_app_min_instances && floor(var.model_app_max_instances) == var.model_app_max_instances
    error_message = "model_app_max_instances must be a whole number of at least 1 and not below model_app_min_instances."
  }
}

variable "model_app_concurrency" {
  description = "Requests one model app instance handles at the same time. One instance with 1 GiB carried 100 parallel streaming calls at under 10 % CPU."
  type        = number
  default     = 250

  validation {
    condition     = var.model_app_concurrency >= 1 && var.model_app_concurrency <= 1000 && floor(var.model_app_concurrency) == var.model_app_concurrency
    error_message = "model_app_concurrency must be a whole number from 1 to 1000."
  }
}

# --- Artifacts ---

variable "artifacts" {
  description = "Deploy artifacts. Needs artifacts_oidc and a stack version that contains artifacts. See ../../docs/artifacts.md."
  type        = bool
  default     = false

  validation {
    condition     = !var.artifacts || contains(keys(local.manifest.images), "artifacts")
    error_message = "Stack version ${var.stack_version} does not contain artifacts. Choose a stack_version whose manifest lists it under images, or set artifacts = false."
  }

  validation {
    condition     = !var.artifacts || tonumber(split(".", local.manifest.images.weldall.version)[0]) > 0 || tonumber(split(".", local.manifest.images.weldall.version)[1]) >= 28
    error_message = "Artifacts needs Weldall 0.28.0 or newer; stack version ${var.stack_version} has ${local.manifest.images.weldall.version}."
  }
}

variable "artifacts_deploy_services" {
  description = "Stage switch of artifacts, also in an environment that already runs. false: its secrets and database only. true after run.sh prepare and the client secret."
  type        = bool
  default     = false
}

variable "artifacts_oidc" {
  description = <<-EOT
    Login app for the browser at the identity provider Weldall signs people in with. issuer:
    https://login.microsoftonline.com/<tenant-id>/v2.0 (tenant ID in lowercase),
    https://accounts.google.com or another OpenID Connect issuer. display_name: text on the
    login button. The client secret goes into the secret artifacts-oidc-client-secret by hand.
  EOT
  type = object({
    issuer                = string
    client_id             = string
    allowed_email_domains = optional(list(string), [])
    display_name          = optional(string)
  })
  default = null

  validation {
    condition     = !var.artifacts || var.artifacts_oidc != null
    error_message = "Artifacts needs artifacts_oidc, the login app at your identity provider."
  }

  validation {
    condition     = var.artifacts_oidc == null ? true : can(regex(startswith(var.artifacts_oidc.issuer, "https://login.microsoftonline.com") ? "^https://login\\.microsoftonline\\.com/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/v2\\.0$" : "^https://", var.artifacts_oidc.issuer))
    error_message = "The issuer in artifacts_oidc must start with https://; for Microsoft it is https://login.microsoftonline.com/<tenant-id>/v2.0 with the tenant ID in lowercase."
  }

  validation {
    condition     = try(var.artifacts_oidc.issuer != "https://accounts.google.com" || length(var.artifacts_oidc.allowed_email_domains) > 0, true)
    error_message = "With Google as issuer, artifacts_oidc needs allowed_email_domains."
  }
}

variable "artifacts_default_locale" {
  description = "Language of the interface when a browser asks for none that artifacts has: en or de."
  type        = string
  default     = "en"

  validation {
    condition     = contains(["en", "de"], var.artifacts_default_locale)
    error_message = "artifacts_default_locale must be en or de."
  }
}

variable "artifacts_time_zone" {
  description = "Time zone of the dates artifacts shows, such as Europe/London. Null: its default, Europe/Berlin."
  type        = string
  default     = null
}

variable "artifacts_retention_days" {
  description = "Days after which artifacts deletes content nobody has touched. Null: its default, 90."
  type        = number
  default     = null

  validation {
    condition     = var.artifacts_retention_days == null ? true : var.artifacts_retention_days >= 1 && floor(var.artifacts_retention_days) == var.artifacts_retention_days
    error_message = "artifacts_retention_days must be a whole number of at least 1, or null."
  }
}
