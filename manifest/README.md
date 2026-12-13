# Release manifests

One file per stack version, named `YEAR.MONTH.N.yaml`. It names the images, by version and digest, that run together, the matching `@weldall/cli` version and the oldest client that works with the set.

```yaml
stack: 2026.12.1
images:
  weldall: { image, version, digest }
  registry: { image, version, digest }
  model-app: { image, version, digest }
cli: 0.31.0            # npm install --global @weldall/cli@0.31.0
client-minimum: 1.63.1
upgrade-order: [weldall, registry, model-app]
```

Deploy images by digest. Each part migrates its own database when it starts, so upgrade one part at a time in `upgrade-order` and check it before the next. Weldall goes first, because a part may need the Weldall version of its manifest. For a rollback go in reverse order, and per part deploy the old image before you restore a backup: the other way round, the new version can migrate the restored database again on its next start. You can replace a digest with a newer patch release of the same part when you need a fix before the next stack version; the manifest then no longer describes what you run.

## Candidates

`.github/workflows/candidate.yml` runs daily. When Docker Hub has a newer `X.Y.Z` tag of an image, or npm a newer `@weldall/cli`, it writes the next manifest with `.github/scripts/candidate.sh` and opens a pull request. A part whose image has the label `ai.weldall.requires-weldall` with a version newer than the candidate's Weldall stays at its current version. None of the images carries this label yet. `client-minimum` is changed by hand, because client releases are not on Docker Hub.

A candidate is merged after the candidate test passed for it.

## Candidate test

`.github/workflows/test-candidate.yml`, started by hand with the manifest's path, on the candidate's branch. In a dedicated Google Cloud project it builds Weldall with `terraform/weldall` from scratch (stage 1, secrets, database grant, stage 2), runs `run.sh verify`, checks that the running revision has the manifest's Weldall digest, and destroys everything again, also after a failure. Registry and model app are not part of the test yet, because their Terraform is not in this repository.

If the tear-down fails, the state stays in the bucket under `candidate/<run id>`: run `terraform init` with that prefix and `terraform destroy` from `terraform/weldall`.

### What the test project needs

Set up once by someone with rights to create projects and assign roles:

- A Google Cloud project with billing, used for nothing else.
- APIs: `run`, `sqladmin`, `secretmanager`, `iam`, `cloudresourcemanager`, `serviceusage`, `artifactregistry`, `iamcredentials`, `sts`.
- A bucket `PROJECT-tfstate` in `europe-west3` with versioning, uniform bucket-level access and public access prevention.
- An Artifact Registry remote repository `dockerhub` for Docker Hub in `europe-west3` (command in `terraform/weldall-server/README.md`, Troubleshooting). Cloud Run often does not find new tags through Google's Docker Hub mirror.
- A service account for the test with these roles on the project: `roles/cloudsql.admin`, `roles/run.admin`, `roles/secretmanager.admin`, `roles/iam.serviceAccountAdmin`, `roles/iam.serviceAccountUser`, `roles/resourcemanager.projectIamAdmin`, `roles/serviceusage.serviceUsageAdmin`, `roles/logging.viewer`, and `roles/storage.objectAdmin` on the state bucket.
- Workload Identity Federation for GitHub Actions: a pool with a GitHub provider that only accepts `assertion.repository == 'seibert-external/weldall-stack'`, and `roles/iam.workloadIdentityUser` for that principal on the service account. No key is created.
- Repository variables (not secrets, they are identifiers): `GCP_TEST_PROJECT`, `GCP_WORKLOAD_IDENTITY_PROVIDER` (full resource name of the provider), `GCP_TEST_SERVICE_ACCOUNT` (e-mail).

### Cost

Rough estimate, not measured. A run takes about 30 to 45 minutes, most of it creating and deleting the Cloud SQL instance (`db-f1-micro`). Google Cloud: a few cents per run, plus a few cents a month for the cached images in Artifact Registry and the state bucket. GitHub Actions minutes for a private repository: about 0.30 € per run. Nothing runs between tests.
