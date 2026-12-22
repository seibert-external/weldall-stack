# Runs the module against a mocked Google provider: no project, no credentials, nothing
# created. Stage 2 runs use apply, so that the secrets of stage 1 exist in the mocked state.
# Run from terraform/weldall-stack: terraform init && terraform test
mock_provider "google" {
  mock_data "google_project" {
    defaults = { number = "123456789012" }
  }
  mock_data "google_secret_manager_secret_version" {
    defaults = { secret_data = "{\"kty\":\"EC\",\"crv\":\"P-256\",\"x\":\"public-x\",\"y\":\"public-y\"}" }
  }
  mock_resource "google_service_account" {
    defaults = {
      email  = "run@test-project.iam.gserviceaccount.com"
      member = "serviceAccount:run@test-project.iam.gserviceaccount.com"
    }
  }
  mock_resource "google_sql_database_instance" {
    defaults = { connection_name = "test-project:europe-west3:weldall-db" }
  }
}

variables {
  project       = "test-project"
  stack_version = "2026.12.1"
  model_providers = [{
    id     = "vertex", type = "vertex", displayName = "Vertex AI", project = "test-project", location = "europe-west4",
    models = [{ id = "google/gemini", displayName = "Gemini", supportsVision = true, contextLimit = 1000000 }]
  }]
}

run "stage_1_builds_no_service" {
  command = plan

  assert {
    condition     = length(google_cloud_run_v2_service.registry) == 0 && length(google_cloud_run_v2_service.model_app) == 0
    error_message = "Stage 1 must not deploy a service."
  }
  assert {
    condition     = length(output.weldall_config) == 0
    error_message = "Stage 1 has no Weldall configuration yet."
  }
  assert {
    condition     = length(output.prepare.grants) == 3
    error_message = "Stage 1 must name the grants for Weldall, registry and model app."
  }
}

run "stage_2_deploys_by_digest_and_writes_config" {
  command = apply

  variables {
    deploy_services  = true
    model_app_scopes = ["model-app:premium"]
    model_providers = [{
      id     = "local-llm", type = "openai", displayName = "Local", baseUrl = "https://llm.example.com/v1",
      models = [{ id = "m", displayName = "M", supportsVision = false, contextLimit = 128000 }]
    }]
  }

  assert {
    condition     = google_cloud_run_v2_service.registry[0].template[0].containers[0].image == "europe-west3-docker.pkg.dev/test-project/dockerhub/seibertgroup/weldall-registry@sha256:505b80aed710c048e17dab617f68cc8a2c59df49de904a2e5c42c241e9e8a282"
    error_message = "The registry must come by the manifest's digest."
  }
  assert {
    condition     = google_cloud_run_v2_service.model_app[0].template[0].containers[0].image == "europe-west3-docker.pkg.dev/test-project/dockerhub/seibertgroup/weldall-model-app@sha256:2dba676bfa4e8d0a1a785f6b0a3ad37d415e77d61df6602295156091d013ef05"
    error_message = "The model app must come by the manifest's digest."
  }
  assert {
    condition     = toset(keys(output.weldall_config)) == toset(["model-app.yml", "registry.yml"])
    error_message = "Stage 2 must write registry.yml and model-app.yml."
  }
  assert {
    condition     = strcontains(output.weldall_config["registry.yml"], "resourceIdentifier: https://weldall-registry-123456789012.europe-west3.run.app/api")
    error_message = "registry.yml must name the registry's URL."
  }
  assert {
    condition     = strcontains(output.weldall_config["model-app.yml"], "- model-app:premium")
    error_message = "model_app_scopes must be on the model app's resource."
  }
  assert {
    condition     = google_secret_manager_secret.model_app["MODEL_APP_PROVIDER_LOCAL_LLM_API_KEY"].secret_id == "model-app-provider-local-llm-api-key"
    error_message = "Each OpenAI-compatible provider gets its key secret from Terraform."
  }
}

run "digest_override_wins" {
  command = plan

  variables {
    deploy_services  = true
    digest_overrides = { model-app = "sha256:1111111111111111111111111111111111111111111111111111111111111111" }
  }

  assert {
    condition     = endswith(google_cloud_run_v2_service.model_app[0].template[0].containers[0].image, "@sha256:1111111111111111111111111111111111111111111111111111111111111111")
    error_message = "A digest override must replace the manifest's digest."
  }
}

run "server_only" {
  command = plan

  variables {
    deploy_services = true
    registry        = false
    model_app       = false
  }

  assert {
    condition     = length(google_service_account.registry) == 0 && length(google_service_account.model_app) == 0 && length(output.prepare.grants) == 1
    error_message = "Without parts, only Weldall is built."
  }
}

run "separate_parts_instance" {
  command = plan

  variables {
    separate_parts_instance = true
  }

  assert {
    condition     = google_sql_database_instance.parts[0].name == "weldall-db-parts" && google_sql_database.registry[0].instance == "weldall-db-parts" && length(output.prepare.shared_db_users) == 0
    error_message = "With a separate instance, the parts' databases live on weldall-db-parts."
  }
}

run "model_app_scales_from_0_2_0" {
  command = apply

  variables {
    stack_version           = "2026.12.2"
    deploy_services         = true
    model_app_max_instances = 4
  }

  assert {
    condition     = google_cloud_run_v2_service.model_app[0].template[0].scaling[0].max_instance_count == 4
    error_message = "With model app 0.2.0, the model app scales to model_app_max_instances."
  }
}

run "model_app_older_than_0_2_0_stays_at_one" {
  command = plan

  variables {
    stack_version           = "2026.12.1"
    deploy_services         = true
    model_app_max_instances = 4
  }

  expect_failures = [google_cloud_run_v2_service.model_app]
}

override_resource {
  target = google_service_account.artifacts["render"]
  values = {
    email  = "artifacts-render-run@test-project.iam.gserviceaccount.com"
    member = "serviceAccount:artifacts-render-run@test-project.iam.gserviceaccount.com"
  }
}

# No stack version contains artifacts yet, hence the manifests in tests/manifest.
run "artifacts_off_by_default" {
  command = plan

  variables {
    deploy_services = true
  }

  assert {
    condition     = output.artifacts == null && length(google_service_account.artifacts) == 0 && length(google_secret_manager_secret.artifacts) == 0
    error_message = "Without artifacts = true, nothing of artifacts is built."
  }
}

run "artifacts_stage_1" {
  command = plan

  variables {
    manifest_directory      = "tests/manifest"
    stack_version           = "2000.1.1"
    deploy_services         = true
    separate_parts_instance = true
    artifacts               = true
    artifacts_oidc          = { issuer = "https://login.example.com", client_id = "artifacts-login" }
  }

  assert {
    condition     = length(google_cloud_run_v2_service.registry) == 1 && length(google_cloud_run_v2_service.artifacts) == 0 && length(google_cloud_run_v2_service.artifacts_render) == 0
    error_message = "Artifacts gets its secrets and database first, while the other parts run."
  }
  assert {
    condition     = google_sql_database.artifacts[0].instance == "weldall-db-parts" && length(google_secret_manager_secret.artifacts) == 8 && output.artifacts.grant.instance == "weldall-db-parts"
    error_message = "Stage 1 builds the database on the parts' instance, eight secrets, and names the grant."
  }
  assert {
    condition     = output.artifacts.url == "https://weldall-artifacts-123456789012.europe-west3.run.app"
    error_message = "The URL for the login app's redirect URI must be known in stage 1."
  }
}

run "artifacts_stage_2_separates_render" {
  command = apply

  variables {
    manifest_directory        = "tests/manifest"
    stack_version             = "2000.1.1"
    deploy_services           = true
    artifacts                 = true
    artifacts_deploy_services = true
    artifacts_time_zone       = "Europe/London"
    artifacts_oidc            = { issuer = "https://login.example.com", client_id = "artifacts-login", allowed_email_domains = ["example.com", "example.org"] }
  }

  assert {
    condition = alltrue([
      for service in [google_cloud_run_v2_service.artifacts[0], google_cloud_run_v2_service.artifacts_render[0]] :
      endswith(service.template[0].containers[0].image, "/weldall-artifacts@sha256:0000000000000000000000000000000000000000000000000000000000000004")
    ])
    error_message = "Both services must run the manifest's image by digest."
  }
  assert {
    condition = (
      google_cloud_run_v2_service.artifacts[0].template[0].scaling[0].max_instance_count == 1 &&
      google_cloud_run_v2_service.artifacts[0].template[0].scaling[0].min_instance_count == 1 &&
      !google_cloud_run_v2_service.artifacts[0].template[0].containers[0].resources[0].cpu_idle &&
      google_cloud_run_v2_service.artifacts_render[0].template[0].containers[0].resources[0].cpu_idle
    )
    error_message = "The main service must run as exactly one instance with CPU always; render needs CPU only during requests."
  }
  assert {
    condition = toset([for env in google_cloud_run_v2_service.artifacts_render[0].template[0].containers[0].env : env.name]) == toset([
      "ARTIFACTS_ROLE", "ARTIFACTS_PUBLIC_ORIGIN", "ARTIFACTS_RENDER_ORIGIN", "ARTIFACTS_DATABASE_POOL_SIZE", "ARTIFACTS_DATABASE_URL", "ARTIFACTS_VIEW_TOKEN_SECRET",
    ])
    error_message = "The render service must get no secret but the view token secret."
  }
  assert {
    condition     = contains(google_cloud_run_v2_service.artifacts_render[0].template[0].containers[0].env[*].value, "postgresql://artifacts-render-run%40test-project.iam@127.0.0.1:5432/artifacts?sslmode=disable")
    error_message = "The render service must use its own database user."
  }
  assert {
    condition     = contains(google_cloud_run_v2_service.artifacts[0].template[0].containers[0].env[*].value, "artifacts-render-run@test-project.iam") && google_sql_user.artifacts["render"].database_roles == null
    error_message = "Main must grant the render user its rights, and that user must have no database role."
  }
  assert {
    condition     = google_cloud_run_v2_service.artifacts_render[0].template[0].service_account == "artifacts-render-run@test-project.iam.gserviceaccount.com" && !contains([for grant in google_secret_manager_secret_iam_member.artifacts : grant.member], "serviceAccount:artifacts-render-run@test-project.iam.gserviceaccount.com")
    error_message = "The render service must not be able to read the other secrets."
  }
  assert {
    condition     = { for env in google_cloud_run_v2_service.artifacts[0].template[0].containers[0].env : env.name => env.value }["ARTIFACTS_ALLOWED_EMAIL_DOMAINS"] == "example.com,example.org"
    error_message = "The mail domains must reach the login."
  }
  assert {
    condition     = { for env in google_cloud_run_v2_service.artifacts[0].template[0].containers[0].env : env.name => env.value }["ARTIFACTS_TIME_ZONE"] == "Europe/London" && { for env in google_cloud_run_v2_service.artifacts[0].template[0].containers[0].env : env.name => env.value }["ARTIFACTS_DEFAULT_LOCALE"] == "en"
    error_message = "Time zone and default language must reach the main service."
  }
  assert {
    condition = (
      yamldecode(output.artifacts.weldall_config["artifacts.yml"]).resources.artifacts.key == "artifacts" &&
      yamldecode(output.artifacts.weldall_config["artifacts.yml"]).resources.artifacts.requestPrefixes == ["https://weldall-artifacts-123456789012.europe-west3.run.app/api/agent", "https://weldall-artifacts-123456789012.europe-west3.run.app/api/mcp"] &&
      yamldecode(output.artifacts.weldall_config["artifacts.yml"]).machines.artifacts_machine.scopes == ["weldall:subject-scopes-check", "weldall:groups-list", "weldall:groups-check"]
    )
    error_message = "artifacts.yml must register the resource with both APIs, and the machine client."
  }
}

run "artifacts_needs_a_manifest_that_has_it" {
  command = plan

  variables {
    stack_version  = "2026.12.4"
    artifacts      = true
    artifacts_oidc = { issuer = "https://login.example.com", client_id = "artifacts-login" }
  }

  expect_failures = [var.artifacts]
}

run "artifacts_needs_weldall_0_28" {
  command = plan

  variables {
    manifest_directory = "tests/manifest"
    stack_version      = "2000.1.2"
    registry           = false
    model_app          = false
    artifacts          = true
    artifacts_oidc     = { issuer = "https://login.example.com", client_id = "artifacts-login" }
  }

  expect_failures = [var.artifacts]
}

run "artifacts_checks_its_values" {
  command = plan

  variables {
    manifest_directory       = "tests/manifest"
    stack_version            = "2000.1.1"
    artifacts                = true
    artifacts_oidc           = { issuer = "https://accounts.google.com", client_id = "artifacts-login" }
    artifacts_default_locale = "fr"
    artifacts_retention_days = 0
  }

  expect_failures = [var.artifacts_oidc, var.artifacts_default_locale, var.artifacts_retention_days]
}

run "artifacts_needs_a_lowercase_tenant" {
  command = plan

  variables {
    manifest_directory = "tests/manifest"
    stack_version      = "2000.1.1"
    artifacts          = true
    artifacts_oidc     = { issuer = "https://login.microsoftonline.com/ABCDEF00-1111-1111-1111-111111111111/v2.0", client_id = "artifacts-login" }
  }

  expect_failures = [var.artifacts_oidc]
}
