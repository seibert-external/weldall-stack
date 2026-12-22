# weldall-stack

Terraform module for Weldall with its parts on Google Cloud: the Weldall server (module [`../weldall-server`](../weldall-server/README.md)), the registry and the model app. The images of one stack version in [`../../manifest`](../../manifest/README.md) are deployed by digest. The environment [`../weldall`](../weldall) uses the module; the steps below run there.

## What it builds

| Part | Switch | Resources |
|---|---|---|
| Weldall | always | everything in `../weldall-server`: Cloud SQL instance, service account, seven secrets, Cloud Run service, optionally load balancer and discovery proxy |
| Registry | `registry` | service account `registry-run`, database `registry`, four secrets (six with `registry_github`), Cloud Run service `weldall-registry` |
| Model app | `model_app` | service account `model-app` with a custom role for model calls only, database `model_app`, five secrets plus one per OpenAI-compatible provider, Cloud Run service `model-app` |
| Artifacts | `artifacts`, off by default | service accounts `artifacts-run` and `artifacts-render-run`, database `artifacts`, eight secrets, Cloud Run services `weldall-artifacts` and `weldall-artifacts-render`. Has a stage switch of its own, see [`../../docs/artifacts.md`](../../docs/artifacts.md) |
| Images | always | Artifact Registry remote repository `dockerhub` for Docker Hub; Cloud Run's own Docker Hub mirror does not always find new tags. If the project already has a repository of that name, import it before the first apply: `terraform import module.stack.google_artifact_registry_repository.dockerhub projects/PROJECT/locations/REGION/repositories/dockerhub` |

Each part has its own database user without a password, through the Cloud SQL Auth Proxy as in `../weldall-server`. Registry and model app are public on their `run.app` URLs and check Weldall's tokens themselves. Further parts, such as automations, come as further switches once they have a published image.

Keys never enter the Terraform state: Terraform creates empty secrets, a script fills them. The only secret values Terraform reads are the public halves of the machine keys, for the Weldall configuration.

## Database: one instance or two

By default the parts get their databases on Weldall's instance. With `separate_parts_instance = true` they share a second instance, `INSTANCE_NAME-parts`.

- One instance costs less. But restoring a backup, for example for a Weldall rollback, also resets the parts to that point, and with artifacts everything people created since.
- Two instances keep Weldall's backups and restores apart from the parts'. The second instance costs as much as the first, about 56 EUR a month for `db-custom-1-3840`.

Each part has a database of its own on its instance, never only a schema.

## Runtime

Weldall and the registry each run as exactly one instance, because their replay protection lives in process memory. `weldall_min_instances` (0 or 1) keeps Weldall's instance running, so the first request after a quiet time does not wait for a start; that costs an instance that always runs. `weldall_memory` sets Weldall's memory (default 512 MiB).

The model app keeps its replay protection in its database from version 0.2.0 on, so Cloud Run may run several instances: between `model_app_min_instances` (default 0) and `model_app_max_instances` (default 1), each with up to `model_app_concurrency` streaming calls (default 250), 1 GiB and a request timeout of an hour. One instance carried 100 parallel calls of 50,000 to 120,000 input tokens at under 10 % CPU. With an older model app, `model_app_max_instances` must stay 1; the module refuses more. Each model app instance opens up to 4 database connections: `model_app_max_instances` x 4 plus the other connections on the same instance (Weldall's and the registry's, unless `separate_parts_instance`) must stay below its `max_connections` (100 on `db-custom-1-3840`, 25 on `db-f1-micro`). Past a few hundred parallel calls, the limit is the model provider's quota.

Artifacts runs as two services: `weldall-artifacts`, one instance with 2 GiB that always runs, and `weldall-artifacts-render`, 0 to 4 instances with 1 GiB. They open up to 10 and 2 database connections per instance, 18 together and up to 36 while an update replaces the revisions. With the other parts on the same instance, the 25 of `db-f1-micro` are too few; use `db-custom-1-3840` or larger.

## From zero

Prerequisites: a Google Cloud project with billing, Terraform 1.9 or newer, `gcloud` with the beta component, `node`, `jq`, `curl`, the Weldall CLI in the manifest's version, and the roles in [`../weldall-server/README.md`](../weldall-server/README.md) plus `roles/iam.roleAdmin` and `roles/artifactregistry.admin` (or Owner).

All commands run in `terraform/weldall`.

1. **Values.** `cp terraform.tfvars.example terraform.tfvars` and fill it in: project, `stack_version`, domain or none, which parts, the model providers. Artifacts has steps of its own in [`../../docs/artifacts.md`](../../docs/artifacts.md#on-google-cloud), which fit into these.
2. **State bucket**, once: `./run.sh bootstrap`, then `./run.sh init`.
3. **Stage 1:** `terraform apply` with `deploy_services = false`. Everything except the Cloud Run services is built. With a domain, the output `stack.issuer_url` is final now and the A record can be set (see `../weldall-server/README.md`, "Own domain").
4. **Keys and grants:** `./run.sh prepare`. It generates the keys of Weldall and its parts in Secret Manager and runs the one-time database grant of every part, before any of them starts. Nothing is printed.
5. **By hand, only if used:** the API key of each OpenAI-compatible provider (`terraform output -json stack | jq .provider_key_secrets` names the secrets, which stage 1 created), the GitHub App's key for the registry (`registry-github-private-key`), the client secret of artifacts' login app (`artifacts-oidc-client-secret`), and with `install` the login app's client secret (`weldall-install-oidc-client-secret`):

   ```sh
   gcloud secrets versions add SECRET --project "$PROJECT" --data-file=-   # paste, then Ctrl-D
   ```
6. **Stage 2:** set `deploy_services = true` and `terraform apply`. Weldall starts first, then the registry, the model app and, with `artifacts_deploy_services = true`, artifacts.
7. **Check:** `./run.sh verify` checks Weldall (issuer, migrations, database users). `curl "$(terraform output -json stack | jq -r .registry_url)/health"` and the same for `model_app_url` answer `{"status":"ok"}`.
8. **Install Weldall** with the browser installer or `install`, as in `../weldall-server/README.md`.
9. **Register the parts in Weldall.** First create the [configuration repository](../../docs/weldall-config.md). `./run.sh config DIR` writes `registry.yml`, `model-app.yml` and, with artifacts, `artifacts.yml` into `DIR`, for example `weldall/stack` in that repository. They declare each part as a resource with its scopes and its machine client with the public key. Do not edit them: they are overwritten on the next run. Further scopes on a resource come from `registry_scopes` and `model_app_scopes`; declare those scopes in a file of your own. In `weldall.yml`, point the client policy to the model app by adding this under `cli.policy`:

   ```yaml
       modelAccess:
         app: <model_app_url>
   ```

   Run `weldall plan`: it shows each resource with its scopes, which is the moment to check what the parts may do. Then `weldall up`, and commit the YAML and the lockfile.
10. **People:** give `registry:agents` and `model-app:use` to the people who may use the parts, and `registry:admin` to those who may delete anyone's agent, as assignments in the Weldall configuration or in Weldall's administration. People share agents through scopes: declare the scopes they share with in a file of your own and list them in `registry_scopes`, so that they are on the registry's resource. A model behind a scope of its own needs that scope in `model_app_scopes`.

That is two applies and one script; step 5 only for what you use.

## Upgrade

Raise `stack_version` and apply. Each part migrates its database when it starts; the apply rolls out Weldall, then the registry, the model app and artifacts (the manifests' `upgrade-order`) and stops at the first revision that does not become ready. Take a backup first. For a rollback see the manifest README and `../weldall-server/README.md`, "Rollback". `digest_overrides` replaces one part's digest, for a fix that is not in a stack version yet.

When the generated configuration changes (another URL, a rotated machine key), run `./run.sh config DIR` again, then `weldall plan` and `weldall up`.

## Tested

`terraform validate` and `terraform test` in this directory, which runs the module against a mocked Google provider: stage 1 without services, stage 2 by digest with the generated configuration, a digest override, Weldall alone, the second instance, and artifacts with a manifest under `tests/manifest`. The module has not yet been applied to a real project; the candidate test (`../../manifest/README.md`) does that once its test project exists.
