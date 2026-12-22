# Release manifests

One file per stack version, named `YEAR.MONTH.N.yaml`, where N counts every stack version of that month, fixes included. The stack gets a calendar version because each part keeps its own version number. It names the images, by version and digest, that run together, the matching `@weldall/cli` version and the oldest client that works with the set.

```yaml
stack: 2026.12.1
images:
  weldall: { image, version, digest }
  registry: { image, version, digest }
  model-app: { image, version, digest }
cli: 0.31.0            # npm install --global @weldall/cli@0.31.0
client-minimum: 1.63.1
upgrade-order: [weldall, registry, model-app]
upgrade-notes: [...]   # optional, what to know before upgrading to this version
```

Each part migrates its own database when it starts, so upgrade one part at a time in `upgrade-order` and check it before the next. Weldall goes first, because a part may need the Weldall version of its manifest. For a rollback go in reverse order; per part, the old image goes out before the backup is restored (see Rollback in `terraform/weldall-server/README.md`). `upgrade-notes`, when present, says what is special about the upgrade to this stack version, for example a part that cannot go back to its earlier image. They are added by hand to a candidate and not carried into the next one. You can replace a digest with a newer patch release of the same part when you need a fix before the next stack version; the manifest then no longer describes what you run.

`terraform/weldall-stack` deploys the images of one manifest by digest within one apply, Weldall first, then registry, model app and artifacts: a part's new revision goes out only after the one before it is ready. To check what runs, compare the running digest with the manifest:

```sh
revision=$(gcloud run services describe weldall --project PROJECT --region REGION --format='value(status.latestReadyRevisionName)')
gcloud run revisions describe "$revision" --project PROJECT --region REGION --format=json \
  | jq -r '.status.containerStatuses[] | select(.name == "weldall") | .imageDigest'
```

## Candidates

`.github/workflows/candidate.yml` runs daily. When Docker Hub has a newer `X.Y.Z` tag of an image, or npm a newer `@weldall/cli`, it writes the next manifest with `.github/scripts/candidate.sh` and opens a pull request. A part whose image has the label `ai.weldall.requires-weldall` (reverse DNS of weldall.ai) with an `X.Y.Z` version newer than the candidate's Weldall stays at its current version. The image of artifacts will carry this label; the others do not yet. `client-minimum` is changed by hand, because client releases are not on Docker Hub.

A candidate is merged after the candidate test passed for it. CLI and client in a candidate are checked by hand, because the test does not run them (see below).

## Add a part

A new part enters a manifest by hand, once; after that, the daily candidate keeps it current. No manifest contains artifacts yet. Once its image is on Docker Hub, add this to a candidate whose Weldall is 0.28.0 or newer, with the digest from `curl -fsS https://hub.docker.com/v2/namespaces/seibertgroup/repositories/weldall-artifacts/tags/X.Y.Z | jq -r .digest`, and run the candidate test:

```yaml
images:
  artifacts:
    image: docker.io/seibertgroup/weldall-artifacts
    version: X.Y.Z
    digest: sha256:...
upgrade-order: [weldall, registry, model-app, artifacts]
```

## Candidate test

`.github/workflows/test-candidate.yml`, started by hand with the manifest's path, on the candidate's branch. In a dedicated Google Cloud project it builds the parts of the manifest with `terraform/weldall` from scratch (stage 1, `run.sh prepare`, stage 2), runs `run.sh verify` and the parts' health checks, checks that every running revision has the manifest's digest, and destroys everything again, also after a failure. Not tested yet: login, `weldall plan` with the generated configuration, model calls and the CLI, because they need an installed Weldall with an administrator.

If the tear-down fails, the state stays in the bucket under `candidate/<run id>-<attempt>`: run `terraform init` with that prefix and `terraform destroy` from `terraform/weldall`.

### What the test project needs

Set up once by someone with rights to create projects and assign roles:

- A Google Cloud project with billing, used for nothing else.
- APIs: `run`, `sqladmin`, `secretmanager`, `iam`, `cloudresourcemanager`, `serviceusage`, `artifactregistry`, `aiplatform`, `iamcredentials`, `sts`.
- A bucket `PROJECT-tfstate` in `europe-west3` with versioning, uniform bucket-level access and public access prevention.
- A service account for the test with these roles on the project: `roles/cloudsql.admin`, `roles/run.admin`, `roles/secretmanager.admin`, `roles/iam.serviceAccountAdmin`, `roles/iam.serviceAccountUser`, `roles/resourcemanager.projectIamAdmin`, `roles/iam.roleAdmin`, `roles/serviceusage.serviceUsageAdmin`, `roles/artifactregistry.admin`, `roles/logging.viewer`, and `roles/storage.objectAdmin` on the state bucket.
- Workload Identity Federation for GitHub Actions: a pool with a GitHub provider whose attribute condition accepts only this workflow, started by hand in this repository: `assertion.repository_id == '<repository id>' && assertion.event_name == 'workflow_dispatch' && assertion.workflow_ref.startsWith('seibert-external/weldall-stack/.github/workflows/test-candidate.yml@')`, and `roles/iam.workloadIdentityUser` for that principal on the service account. No key is created.
- Repository variables (not secrets, they are identifiers): `GCP_TEST_PROJECT`, `GCP_WORKLOAD_IDENTITY_PROVIDER` (full resource name of the provider), `GCP_TEST_SERVICE_ACCOUNT` (e-mail).

### Cost

Rough estimate, not measured. A run takes about 30 to 45 minutes, most of it creating and deleting the Cloud SQL instance (`db-f1-micro`). Google Cloud: a few cents per run, plus a few cents a month for the state bucket. Nothing runs between tests.
