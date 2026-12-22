# The machine clients' public keys, read after run.sh prepare. Only public halves enter
# the state, hence nonsensitive() below.
data "google_secret_manager_secret_version" "registry_machine_public" {
  count = var.registry && var.deploy_services ? 1 : 0

  project = var.project
  secret  = google_secret_manager_secret.registry["WELDALL_MACHINE_PUBLIC_JWK"].secret_id
}

data "google_secret_manager_secret_version" "model_app_machine_public" {
  count = var.model_app && var.deploy_services ? 1 : 0

  project = var.project
  secret  = google_secret_manager_secret.model_app["WELDALL_MACHINE_PUBLIC_JWK"].secret_id
}

data "google_secret_manager_secret_version" "artifacts_machine_public" {
  count = local.artifacts_deployed ? 1 : 0

  project = var.project
  secret  = google_secret_manager_secret.artifacts["WELDALL_MACHINE_PUBLIC_JWK"].secret_id
}

output "issuer_url" {
  description = "Weldall's URL."
  value       = module.server.issuer_url
}

output "registry_url" {
  description = "The registry's URL, or null without it."
  value       = var.registry ? local.registry_url : null
}

output "model_app_url" {
  description = "The model app's URL, or null without it. Weldall's client policy points to it: cli.policy.modelAccess.app in weldall.yml."
  value       = var.model_app ? local.model_app_url : null
}

# All of artifacts in one output, and none of it in the outputs below: their types stay the
# same for environments without artifacts, whose plan therefore stays empty.
output "artifacts" {
  description = "Null without artifacts. Its URLs (the login app's redirect URI is url with /auth/callback), artifacts.yml for Weldall, and what run.sh needs."
  value = var.artifacts ? {
    url        = local.artifacts_url
    render_url = local.artifacts_render_url
    weldall_config = { for key in data.google_secret_manager_secret_version.artifacts_machine_public : "artifacts.yml" => templatefile("${path.module}/templates/artifacts.yml.tftpl", {
      url = local.artifacts_url
      jwk = nonsensitive(jsondecode(key.secret_data))
    }) }
    grant           = { instance = local.parts_name, database = "artifacts", db_user = google_sql_user.artifacts["main"].name }
    shared_db_users = local.separate ? [] : [for user in google_sql_user.artifacts : user.name]
  } : null
}

output "weldall_config" {
  description = "Weldall configuration files by name, for weldall plan and weldall up. Empty in stage 1."
  value = merge(
    length(data.google_secret_manager_secret_version.registry_machine_public) == 0 ? {} : {
      "registry.yml" = templatefile("${path.module}/templates/registry.yml.tftpl", {
        url    = local.registry_url
        github = var.registry_github != null
        scopes = var.registry_scopes
        jwk    = nonsensitive(jsondecode(data.google_secret_manager_secret_version.registry_machine_public[0].secret_data))
      })
    },
    length(data.google_secret_manager_secret_version.model_app_machine_public) == 0 ? {} : {
      "model-app.yml" = templatefile("${path.module}/templates/model-app.yml.tftpl", {
        url    = local.model_app_url
        scopes = var.model_app_scopes
        jwk    = nonsensitive(jsondecode(data.google_secret_manager_secret_version.model_app_machine_public[0].secret_data))
      })
    },
  )
}

output "prepare" {
  description = "What run.sh prepare needs: the parts to generate keys for and the database grants."
  value = {
    registry        = var.registry
    registry_github = var.registry_github != null
    model_app       = var.model_app
    grants = concat(
      [{ instance = module.server.instance_name, database = module.server.database_name, db_user = module.server.database_user }],
      var.registry ? [{ instance = local.parts_name, database = "registry", db_user = google_sql_user.registry[0].name }] : [],
      var.model_app ? [{ instance = local.parts_name, database = "model_app", db_user = google_sql_user.model_app[0].name }] : [],
    )
    # Database users on Weldall's instance besides Weldall's, for run.sh verify.
    shared_db_users = local.separate ? [] : concat(
      var.registry ? [google_sql_user.registry[0].name] : [],
      var.model_app ? [google_sql_user.model_app[0].name] : [],
    )
  }
}

output "provider_key_secrets" {
  description = "Secrets that get their value by hand before stage 2, one API key per OpenAI-compatible provider."
  value       = sort(values(local.model_app_provider_keys))
}
