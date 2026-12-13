# One Weldall environment on Google Cloud, built with the module in ../weldall-server.
#
# All values come from terraform.tfvars (copy terraform.tfvars.example). The state bucket
# is passed at init time by ./run.sh init, so nothing in this file is specific to one
# project.
terraform {
  required_version = ">= 1.5.7"

  backend "gcs" {}
}

provider "google" {
  project = var.project
  region  = var.region
}

module "weldall" {
  source = "../weldall-server"

  project                = var.project
  region                 = var.region
  deploy_services        = var.deploy_services
  weldall_version        = var.weldall_version
  weldall_image          = var.weldall_image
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

variable "project" { type = string }
variable "region" { type = string }
variable "deploy_services" { type = bool }
variable "weldall_version" { type = string }
variable "weldall_image" {
  type    = string
  default = "docker.io/seibertgroup/weldall"
}
variable "sql_proxy_version" { type = string }
variable "deploy_discovery_proxy" { type = bool }
variable "proxy_version" { type = string }
variable "instance_name" { type = string }
variable "db_tier" { type = string }
variable "deletion_protection" { type = bool }
variable "sql_data_access_logs" { type = bool }
variable "install" {
  type = object({
    admin_email           = string
    oidc_issuer           = string
    oidc_client_id        = string
    allowed_email_domains = optional(list(string), [])
  })
  default = null
}
variable "domain" {
  type    = string
  default = null
}

output "weldall" {
  value = module.weldall
}
