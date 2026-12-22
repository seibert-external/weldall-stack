# One Weldall environment on Google Cloud: Weldall, registry, model app and artifacts,
# built with the module in ../weldall-stack. Descriptions of the values are in its variables.tf.
#
# All values come from terraform.tfvars (copy terraform.tfvars.example). The state bucket
# is passed at init time by ./run.sh init, so nothing in this file is specific to one
# project.
terraform {
  required_version = ">= 1.9"

  backend "gcs" {}
}

provider "google" {
  project = var.project
  region  = var.region
}

module "stack" {
  source = "../weldall-stack"

  project                      = var.project
  region                       = var.region
  stack_version                = var.stack_version
  digest_overrides             = var.digest_overrides
  deploy_services              = var.deploy_services
  deletion_protection          = var.deletion_protection
  domain                       = var.domain
  install                      = var.install
  deploy_discovery_proxy       = var.deploy_discovery_proxy
  proxy_version                = var.proxy_version
  sql_proxy_version            = var.sql_proxy_version
  weldall_min_instances        = var.weldall_min_instances
  weldall_memory               = var.weldall_memory
  sql_data_access_logs         = var.sql_data_access_logs
  instance_name                = var.instance_name
  db_tier                      = var.db_tier
  separate_parts_instance      = var.separate_parts_instance
  registry                     = var.registry
  registry_github              = var.registry_github
  registry_reverification_days = var.registry_reverification_days
  registry_scopes              = var.registry_scopes
  model_app                    = var.model_app
  model_providers              = var.model_providers
  model_app_daily_token_limit  = var.model_app_daily_token_limit
  model_app_daily_token_limits = var.model_app_daily_token_limits
  model_app_scopes             = var.model_app_scopes
  model_app_min_instances      = var.model_app_min_instances
  model_app_max_instances      = var.model_app_max_instances
  model_app_concurrency        = var.model_app_concurrency
  artifacts                    = var.artifacts
  artifacts_deploy_services    = var.artifacts_deploy_services
  artifacts_oidc               = var.artifacts_oidc
  artifacts_default_locale     = var.artifacts_default_locale
  artifacts_time_zone          = var.artifacts_time_zone
  artifacts_retention_days     = var.artifacts_retention_days
}

variable "project" { type = string }
variable "region" { type = string }
variable "stack_version" { type = string }
variable "digest_overrides" {
  type    = map(string)
  default = {}
}
variable "deploy_services" { type = bool }
variable "deletion_protection" { type = bool }
variable "domain" {
  type    = string
  default = null
}
variable "install" {
  type = object({
    admin_email           = string
    oidc_issuer           = string
    oidc_client_id        = string
    allowed_email_domains = optional(list(string), [])
  })
  default = null
}
variable "deploy_discovery_proxy" {
  type    = bool
  default = false
}
variable "proxy_version" {
  type    = string
  default = null
}
variable "sql_proxy_version" {
  type    = string
  default = "2.28.0"
}
variable "weldall_min_instances" {
  type    = number
  default = 0
}
variable "weldall_memory" {
  type    = string
  default = "512Mi"
}
variable "sql_data_access_logs" {
  type    = bool
  default = false
}
variable "instance_name" {
  type    = string
  default = "weldall-db"
}
variable "db_tier" {
  type    = string
  default = "db-custom-1-3840"
}
variable "separate_parts_instance" {
  type    = bool
  default = false
}
variable "registry" {
  type    = bool
  default = true
}
variable "registry_github" {
  type = object({
    app_id          = string
    installation_id = string
    organization    = string
    reviewer_team   = optional(string)
    templates       = map(string)
  })
  default = null
}
variable "registry_reverification_days" {
  type    = number
  default = null
}
variable "registry_scopes" {
  type    = list(string)
  default = []
}
variable "model_app_scopes" {
  type    = list(string)
  default = []
}
variable "model_app" {
  type    = bool
  default = true
}
variable "model_providers" {
  type    = any
  default = []
}
variable "model_app_daily_token_limit" {
  type    = number
  default = null
}
variable "model_app_daily_token_limits" {
  type    = map(number)
  default = {}
}
variable "model_app_min_instances" {
  type    = number
  default = 0
}
variable "model_app_max_instances" {
  type    = number
  default = 1
}
variable "model_app_concurrency" {
  type    = number
  default = 250
}
variable "artifacts" {
  type    = bool
  default = false
}
variable "artifacts_deploy_services" {
  type    = bool
  default = false
}
variable "artifacts_oidc" {
  type = object({
    issuer                = string
    client_id             = string
    allowed_email_domains = optional(list(string), [])
    display_name          = optional(string)
  })
  default = null
}
variable "artifacts_default_locale" {
  type    = string
  default = "en"
}
variable "artifacts_time_zone" {
  type    = string
  default = null
}
variable "artifacts_retention_days" {
  type    = number
  default = null
}

output "stack" {
  # Without artifacts, its output is left out: turning nothing on changes nothing.
  value = { for name, value in module.stack : name => value if name != "artifacts" || var.artifacts }
}
