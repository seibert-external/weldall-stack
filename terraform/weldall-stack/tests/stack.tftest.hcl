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
