# Weldall on Google Cloud (Terraform module)

This module runs Weldall on Cloud Run with Cloud SQL for PostgreSQL 16 and Secret Manager, **without any database password**:

- The Cloud SQL Auth Proxy runs as a sidecar container next to Weldall and logs in to the database with the identity of the service account `weldall-run` (automatic IAM database authentication).
- Weldall connects to `127.0.0.1:5432`. `POSTGRES_URL` is a plain environment variable without a password.
- Terraform creates the secrets without values. A script writes the values directly to Secret Manager, so no secret value ever appears in the Terraform state or plan.

It creates:

| Resource | Details |
|---|---|
| APIs | `run`, `sqladmin`, `secretmanager`, `iam`, `cloudresourcemanager` (never disabled on destroy) |
| Cloud SQL instance | PostgreSQL 16, Enterprise edition, `cloudsql.iam_authentication=on`, public IP without authorized networks, automated backups, Data API disallowed, no `postgres` password |
| Database | `weldall` |
| Database user | `weldall-run@PROJECT.iam`, type `CLOUD_IAM_SERVICE_ACCOUNT`, no database role |
| Service accounts | `weldall-run` with `roles/cloudsql.client` and `roles/cloudsql.instanceUser`; `weldall-proxy-run` (no role) when the discovery proxy is deployed |
| Secrets | seven `weldall-*` secrets, plus `weldall-install-oidc-client-secret` while `install` is set, replicated only in `region`, readable only by `weldall-run` |
| Cloud Run service `weldall` | Weldall plus the Auth Proxy sidecar, Weldall starts after the proxy passed its startup probe, at most one instance, public |
| Cloud Run service `weldall-discovery-proxy` | optional, for resource servers that cannot reach Weldall directly (page "Discovery proxy" in the Weldall docs) |
| Audit configuration | optional Data Access audit logs (`DATA_WRITE`) for Cloud SQL |
| Load balancer for an own domain | only with `domain`: global external Application Load Balancer (serverless NEG on `weldall`), fixed global IPv4 address, Google-managed certificate, TLS 1.2 minimum, HTTP-to-HTTPS redirect; the `compute` API |

## Prerequisites

- A Google Cloud project with billing enabled and the Owner role (or `roles/cloudsql.admin`, `roles/run.admin`, `roles/secretmanager.admin`, `roles/iam.serviceAccountAdmin`, `roles/resourcemanager.projectIamAdmin`, `roles/serviceusage.serviceUsageAdmin`).
- Terraform 1.5.7 or newer, `gcloud` with the beta component (`gcloud components install beta`; Cloud Shell has it), `node`, `jq`, `curl`.
- No organization policy that forbids a public IP on Cloud SQL (`constraints/sql.restrictPublicIp`) or `allUsers` as Cloud Run invoker (`constraints/iam.allowedPolicyMemberDomains`).
  With `domain`, also none that forbids the global external Application Load Balancer (`constraints/compute.restrictLoadBalancerCreationForTypes`, type `GLOBAL_EXTERNAL_MANAGED_HTTP_HTTPS`). Without Owner, the deploying identity also needs Compute Engine permissions for load balancers, addresses, certificates and SSL policies; this was tested only with Owner.
- The Weldall version you want to run, as a full `X.Y.Z` tag of [`seibertgroup/weldall`](https://hub.docker.com/r/seibertgroup/weldall/tags), and, if needed, of [`seibertgroup/weldall-discovery-proxy`](https://hub.docker.com/r/seibertgroup/weldall-discovery-proxy/tags).
- The issuer URL. By default it is the deterministic Cloud Run URL `https://weldall-PROJECT_NUMBER.REGION.run.app`. If you want your own domain, decide before the first start and set `domain`, see [Own domain](#own-domain).

Terraform authenticates with Application Default Credentials (`gcloud auth application-default login`). Without them, pass a short-lived token per call: `GOOGLE_OAUTH_ACCESS_TOKEN="$(gcloud auth print-access-token)" terraform ...`. This also works for the `gcs` backend.

## Usage

```hcl
module "weldall" {
  source = "../weldall-server" # path or Git URL of this module

  project                = "your-project-id"
  region                 = "europe-west3"
  weldall_version        = "0.18.0"
  # weldall_image        = "europe-west3-docker.pkg.dev/your-project-id/dockerhub/seibertgroup/weldall" # optional, see "Image source"
  deploy_services        = false # stage 1; true from stage 2 on
  deploy_discovery_proxy = true
  proxy_version          = "0.1.1"
  sql_data_access_logs   = true
  domain                 = "weldall.example.com" # optional, see "Own domain"
}

output "weldall" {
  value = module.weldall
}
```

All inputs are in [`variables.tf`](variables.tf), all outputs in [`outputs.tf`](outputs.tf).

## Image source

`weldall_image` is the repository of the Weldall image without tag; the module appends `:${weldall_version}`, or `@${weldall_digest}` when that is set (`../weldall-stack` sets it from the manifest). The default `docker.io/seibertgroup/weldall` pulls from Docker Hub, which Cloud Run does through Google's mirror `mirror.gcr.io`. Set it to an Artifact Registry remote repository for Docker Hub when the mirror does not deliver a tag (see [Troubleshooting](#troubleshooting)) or when images must not come from Docker Hub directly. The Cloud SQL Auth Proxy and the discovery proxy images are not affected by this variable.

## Why the setup has two stages

Two things must exist before Weldall starts for the first time, and neither belongs in Terraform:

1. **A version of every secret.** Cloud Run refuses to create a revision whose secret reference has no version. If Terraform generated the values, they would be stored in the state.
2. **The one-time database grant.** The IAM database user of `weldall-run` starts without privileges, but Weldall applies its migrations on every start and needs `CREATE` on the database and on the schema `public`. The grant runs as the person who sets up the installation, through the Cloud SQL Data API, so no database password exists at any point. A Weldall start *without* the grant leaves a failed migration in `_prisma_migrations`, and every later start stops (see [Troubleshooting](#troubleshooting)).

So the variable `deploy_services` decides whether the Cloud Run services exist. Stage 1 runs with `false`, then the two scripts, then stage 2 with `true`. A variable instead of `terraform apply -target` keeps every apply a full, reviewable plan, and a pipeline can run the same configuration in both stages.

Keep `deploy_services = true` after stage 2. Setting it back to `false` would delete the services; `deletion_protection` (on by default) makes that apply fail instead.

## Setup

Run the commands from the directory of your root configuration (the one that calls the module). Set these shell variables first:

```sh
PROJECT=your-project-id
REGION=europe-west3
INSTANCE=weldall-db          # the module's instance_name
PROJECT_NUMBER=$(gcloud projects describe "$PROJECT" --format="value(projectNumber)")
SCRIPTS=path/to/weldall-server/scripts
```

### 0. Bootstrap: state bucket

Create a bucket for the Terraform state once (in the same project for a test; in production in a project that app deploys cannot reach), with versioning, uniform bucket-level access and public access prevention. Bucket names are global; pick another name if this one is taken. The bucket is not managed by the module and survives `terraform destroy`.

```sh
gcloud storage buckets create "gs://${PROJECT}-tfstate" --project "$PROJECT" \
  --location "$REGION" --uniform-bucket-level-access --public-access-prevention
gcloud storage buckets update "gs://${PROJECT}-tfstate" --versioning
```

Point the backend at it:

```hcl
terraform {
  backend "gcs" {
    bucket = "your-project-id-tfstate"
    prefix = "weldall"
  }
}
```

The state contains no secret values, but it contains resource names and the database connection name. Restrict access to the bucket like any infrastructure state.

### 1. Stage 1: everything except the Cloud Run services

With `deploy_services = false`:

```sh
terraform init
terraform apply
```

Creating the Cloud SQL instance takes 10 to 15 minutes.

Set `sql_data_access_logs = true` already in this stage if you need to prove later who ran the grant in step 3; the Data Access audit log records only what happens after it is switched on.

### 2. Secret values

```sh
"$SCRIPTS/generate-secrets.sh" --project "$PROJECT"
```

The script generates the seven values locally with Node.js, adds each one as the first version of its secret, and prints only the secret names. It never replaces an existing version: a new signing key invalidates issued assertions, and a new encryption key makes stored provider credentials unreadable. Run it again safely; it skips secrets that have a version.

### 3. Database grant

```sh
"$SCRIPTS/grant-database.sh" --project "$PROJECT" --instance "$INSTANCE"
```

The script runs with your `gcloud` identity. It temporarily allows the Data API on the instance, adds you as a temporary IAM database user with `cloudsqlsuperuser`, grants the Weldall database user

```sql
GRANT CREATE ON DATABASE "weldall" TO "weldall-run@PROJECT.iam";
GRANT ALL ON SCHEMA public TO "weldall-run@PROJECT.iam";
```

checks the result, then deletes the temporary user and disallows the Data API again, also when a step fails. Expected end of the output: `Grant OK`, `Remove temporary database user ...`, `Disallow the Data API again` without a warning.

`CREATE ON DATABASE` is needed because the baseline migration runs `CREATE SCHEMA IF NOT EXISTS "public"`, and PostgreSQL checks this privilege before it checks whether the schema exists.

### 4. Stage 2: Cloud Run services

Set `deploy_services = true` and apply:

```sh
terraform apply
```

Terraform waits until the first revision is ready. On the first start, Weldall applies all migrations before it listens; the startup probe allows four minutes for that.

### 5. Verify

```sh
"$SCRIPTS/verify.sh" --project "$PROJECT" --region "$REGION" --instance "$INSTANCE" \
  --proxy-url "https://weldall-discovery-proxy-${PROJECT_NUMBER}.${REGION}.run.app" \
  --grant-audit
```

Leave out `--proxy-url` without the discovery proxy and `--grant-audit` without Data Access logs. With `domain`, pass `--issuer "https://weldall.example.com"`. The script sends its requests to the issuer and checks:

- the issuer, and `invalid_token` from `/api/me/skills` without login,
- with an own domain: HTTP redirects to HTTPS, and the `run.app` URL answers `404` or `403` from the internet,
- in the log of the latest revision: the proxy is ready before the migrations start, all migrations are applied, the server started, and there is no `P1001`, `P3009`, `P3018` or `permission denied` (Weldall's log lines carry no severity, so a severity filter alone misses them),
- `POSTGRES_URL` without password, and no secret that holds a database URL,
- only `postgres`, `weldall-run@PROJECT.iam` and those passed with `--db-user` as database users (the temporary user is gone), Data API disallowed,
- optionally the discovery proxy, and an `ExecuteSql` entry with the identity of the person who ran the grant in the Data Access audit log since the current instance was created (audit logs belong to the project and outlive a deleted instance of the same name).

With Data Access logs on, the audit log shows the whole grant under the identity of the person who ran it (`cloudsql.users.create`, `cloudsql.instances.executeSql`, `cloudsql.instances.login`, `cloudsql.users.delete`), and every database login of Weldall as `cloudsql.instances.login` by `weldall-run@PROJECT.iam.gserviceaccount.com`. The log does not contain the SQL text.

Finally `terraform plan` must report no changes.

Then open the issuer URL and run the installer as described in the Weldall docs, or let Weldall install itself from the `install` variable (see the variable's description). Copy the setup token without printing it, e.g. on macOS:

```sh
gcloud secrets versions access latest --secret weldall-setup-token --project "$PROJECT" | pbcopy
```

After the first administrator can sign in, continue with [Weldall configuration as code](../../docs/weldall-config.md).

## Own domain

By default Weldall runs at its `run.app` URL. With `domain = "weldall.example.com"`, the module puts a global external Application Load Balancer in front of the service:

- a fixed global IPv4 address (output `lb_ip_address`) with HTTPS on port 443 and a redirect from HTTP to HTTPS on port 80,
- a Google-managed certificate for exactly this domain, issued once the domain's A record points to the address,
- `WELDALL_ISSUER = https://weldall.example.com`, and the discovery proxy's `WELDALL_UPSTREAM` likewise,
- ingress of the `weldall` service restricted to internal traffic and Cloud Load Balancing: its `run.app` URL answers `404` from the internet. Cloud Run's startup and liveness probes are not affected.

Cloud Run's own domain mapping is not used: it is in Preview, "not production-ready", and not available in every region (for example not in `europe-west3`); Google recommends the load balancer ([Mapping custom domains](https://cloud.google.com/run/docs/mapping-custom-domains)).

### The issuer is final from the first start

Set `domain` before Weldall starts for the first time, i.e. no later than stage 2. The issuer is part of

- the callback URL you register at your identity provider (`https://weldall.example.com/api/auth/callback/...`) and the redirect URIs of connectors,
- the server metadata and every token Weldall issues; resource servers pass it to `initWeldall`, and employees set it with `weldall config set-issuer`.

The DNS record and the certificate may follow later. Until they are in place, Weldall is not reachable at all, because its `run.app` URL is closed; nobody can use it before then anyway.

### Order for an installation whose DNS is managed by someone else

1. Set `domain` already in stage 1 and apply. The load balancer does not depend on the Cloud Run service, so the address exists after stage 1. Apply does not wait for DNS or the certificate.
2. Read the address from the module output `lb_ip_address` (with the usage example above: `terraform output weldall`) and hand it to whoever manages DNS, with the request for an A record `weldall.example.com` to this address. No other A or AAAA record may exist for the name: the load balancer has IPv4 only, and Google notes that other addresses in the record can make validation fail. If the domain has a CAA record, it must allow `pki.goog` or `letsencrypt.org`; Google recommends allowing both.
3. Continue with the secrets, the grant and stage 2 meanwhile. If you need the discovery proxy and the A record does not resolve yet (`dig +short weldall.example.com` prints nothing), run stage 2 with `deploy_discovery_proxy = false`; see the note below.
4. Wait for the certificate. Provisioning starts once the A record resolves to the address and may take up to 60 minutes after that. It does not need the Weldall service, so the certificate can be `ACTIVE` before stage 2. HTTPS may fail for a few more minutes after `ACTIVE` while the certificate reaches the load balancer. Check with the command in the output `certificate_status_command`:

   ```sh
   gcloud compute ssl-certificates describe CERTIFICATE_NAME --global --project "$PROJECT" \
     --format="get(managed.status,managed.domainStatus)"
   ```

   `ACTIVE` means done. `PROVISIONING` with `FAILED_NOT_VISIBLE` for the domain means Google does not yet see the A record; Google keeps retrying with growing intervals ([Google-managed SSL certificates](https://cloud.google.com/load-balancing/docs/ssl-certificates/google-managed-certs)).
5. If you postponed the discovery proxy: once the A record resolves, set `deploy_discovery_proxy = true` and apply. The certificate need not be active yet.
6. Verify with `verify.sh --issuer https://weldall.example.com`, then run the installer at `https://weldall.example.com`.

**Discovery proxy with an own domain:** nginx in the proxy resolves the host name of `WELDALL_UPSTREAM` once, when it starts, and exits with `host not found in upstream` while the name does not resolve. On Cloud Run, the revision then fails its startup probe within seconds, `terraform apply` stops with `The user-provided container failed to start and listen on the port defined provided by the PORT=8080 environment variable`, and the service stays in the state as tainted; the next apply after the A record exists replaces it. As soon as the name resolves, the proxy starts, even while the certificate is still provisioning, and answers `502` until the certificate is active (it verifies Weldall's certificate); after that it answers without a restart. nginx keeps the resolved address until it restarts, so if the A record changes later, deploy a new proxy revision. The proxy cannot use the `run.app` URL instead, because with this ingress setting that URL accepts only internal traffic, which requires the caller to route through a VPC network ([Restrict network ingress for Cloud Run](https://cloud.google.com/run/docs/securing/ingress)); the proxy has no VPC egress.

### Certificate: why a classic Google-managed certificate

The module uses a classic Google-managed certificate (`google_compute_managed_ssl_certificate`) with load balancer authorization. For one domain whose DNS is managed by another team this is the shortest path: one resource, no further API, and a single DNS record, the A record, which is needed anyway. The certificate renews itself as long as the A record points to the load balancer.

Google recommends [Certificate Manager](https://cloud.google.com/certificate-manager/docs/overview) for new setups; classic certificates "remain supported" with limits (at most 15 per target proxy, no wildcards) that do not matter for a single Weldall domain. Consider Certificate Manager with **DNS authorization** if the certificate must be active *before* the A record is switched, for example when the domain already serves traffic elsewhere: that needs an additional CNAME record that must stay in place for renewals.

### Changing the domain later

In the module, the certificate name derives from the domain, and the new certificate is created before the old one is deleted; the address stays the same. The load balancer then serves only the new certificate, which is issued once the new name points to the address, so plan for HTTPS to fail on both names until it is `ACTIVE`. Weldall restarts with the new issuer. (A domain change has not been tested with this module.) Everything outside this module that holds the old issuer must change with it: the callback URL at the identity provider, the redirect URIs of connectors, the issuer configured in resource servers and in every employee's CLI. Tokens and assertions issued for the old issuer carry the old `iss`. Plan a domain change as a migration, not as a configuration change.

### Discovery proxy under its own domain

The module deploys the discovery proxy at its `run.app` URL, which is enough for resource servers that can reach the internet. If they may only reach your own domains, the module does not build that, but the pattern is the same: a second serverless NEG on `weldall-discovery-proxy`, either as a second host rule in the same URL map with a second domain on the certificate, or as a separate load balancer. Keep the proxy's ingress open to the load balancer, and give resource servers its URL as `discoveryProxyOrigin`.

### Testing without a domain of your own

For a test, a wildcard DNS service such as `sslip.io` maps `A-B-C-D.sslip.io` to the address `A.B.C.D`. The address must then exist before the domain is known, so reserve it before stage 1 and adopt it with an `import` block in stage 1, with `domain` already set to the derived name:

```sh
gcloud services enable compute.googleapis.com --project "$PROJECT"   # once; the module enables it too
gcloud compute addresses create weldall-ip --global --ip-version IPV4 --project "$PROJECT"
gcloud compute addresses describe weldall-ip --global --project "$PROJECT" --format="value(address)"
```

```hcl
import {
  to = module.weldall.google_compute_global_address.weldall[0]
  id = "projects/your-project-id/global/addresses/weldall-ip"
}
```

Remove the `import` block after the apply. Certificate authorities apply rate limits per registered domain, which a widely shared test domain can exhaust; the certificate may then stay in `PROVISIONING`.

### Costs

The load balancer adds an hourly charge for its two forwarding rules (HTTPS and the redirect; up to five rules cost the same, USD 0.025 per hour at the time of writing, roughly USD 18 per month), data processing per GB, and the external IPv4 address; see [Cloud Load Balancing pricing](https://cloud.google.com/load-balancing/pricing).

## Upgrade

1. Take a backup directly before the upgrade and note its ID:

   ```sh
   gcloud sql backups create --instance "$INSTANCE" --project "$PROJECT" --description "before Weldall X.Y.Z"
   gcloud sql backups list --instance "$INSTANCE" --project "$PROJECT" --limit 3
   ```

2. Set `weldall_version` to the new `X.Y.Z` and run `terraform apply`. Only the image of the `weldall` container changes; Cloud Run creates a new revision, which applies the new migrations on start.
3. Run `verify.sh`. The log of the new revision shows only the new migrations, `All migrations have been successfully applied.`, then the server start.

Cloud Run starts the new revision before it stops the old one, so an upgrade causes no downtime. For a few seconds both versions run: the old one keeps answering requests on the already migrated schema until the new revision has passed its startup probe and receives the traffic.

Upgrade the Auth Proxy (`sql_proxy_version`) and the discovery proxy (`proxy_version`) the same way. They store nothing, so no backup is needed for them.

## Rollback

Starting the previous image alone is not enough: the older version starts without a warning and reports `No pending migrations to apply.`, while the database keeps the schema of the newer version. A rollback therefore needs the backup from before the upgrade **and** the previous image, in this order:

1. **Deploy the previous version first.** Set `weldall_version` back to the previous `X.Y.Z` and run `terraform apply`. The older version does not know the newer migrations, so it applies nothing; it starts on the newer schema and reports `No pending migrations to apply.`. Cloud Run then stops the newer revision and never starts it again, because it receives no traffic.

   Do not restore first. Weldall applies its migrations on every start, and Cloud Run starts instances on demand: after scaling to zero, the next request starts a new one, and requests arrive all the time (browsers, the CLI, resource servers, and internet scanners on a public address). As long as the newer version serves the traffic, any start after the restore applies the newer migrations again, and the older version then runs on the newer schema after all.
2. **Restore the backup.** This replaces the whole instance with the state of the backup; everything written after the backup is lost:

   ```sh
   gcloud sql backups restore BACKUP_ID --restore-instance "$INSTANCE" \
     --backup-instance "$INSTANCE" --project "$PROJECT"
   ```

   In a test with a small database on `db-f1-micro`, the operation took 16 minutes, and the database was unreachable for about 13.5 of them. Plan a maintenance window. Meanwhile, pages and API calls that need the database answer `500` (logins, administration, the CLI); `/.well-known/*` and `/api/oauth/jwks` keep answering, so resource servers can still verify assertions issued before. The restore keeps the instance settings, the database users and the grant.
3. **Restart Weldall**, so that the older version starts once against the restored database. The running instance reconnects by itself, but the log of its revision now contains `P1001` and errors from the restore, and `verify.sh` rightly fails on it. Force a new revision and let Terraform remove the label again (one more revision, see [Troubleshooting](#troubleshooting)):

   ```sh
   gcloud run services update weldall --region "$REGION" --project "$PROJECT" --update-labels restart="$(date +%s)"
   terraform apply
   ```

4. Run `verify.sh` (the log of the new revision shows the previous number of migrations and `No pending migrations to apply.`), then `terraform plan`, which must be empty.

The log alone cannot prove the rollback: the older version reports `No pending migrations to apply.` on the newer schema as well. To check the schema, count the rows in `_prisma_migrations` with a read-only SQL session, e.g. the Data API path of `grant-database.sh` with a temporary user that has only `pg_read_all_data`, and remove the user and disallow the Data API afterwards.

CLI sessions that were started before the backup and not refreshed after it keep working. (A refresh between backup and restore was not tested; the rotated refresh token would be missing in the restored database, so a new `weldall login` is probably needed then.)

Do not roll back by sending traffic to an older Cloud Run revision: that reactivates the old image without restoring the database, and the next `terraform apply` would undo it anyway.

## Destroy and rebuild

`deletion_protection` (default `true`) protects the Cloud SQL instance in Terraform and in the Cloud SQL API, the Weldall Cloud Run service in Terraform, and, with `domain`, the load balancer's address in Terraform (`deletion_policy = "PREVENT"`), because the DNS record points to it and a new address has a different IP. Set it to `false` and apply before `terraform destroy`. Destroying deletes the instance **with all its backups**; take an export first if you need the data. It keeps the enabled APIs and the state bucket.

To rebuild, set `deploy_services = false` again and follow [Setup](#setup) from stage 1, including both scripts.

What to know when you rebuild with the same names:

- **Cloud SQL instance:** a deleted instance name can be reused immediately (Google: "The deleted instance name can be reused immediately to create a new instance."). The connection name stays the same.
- **Service accounts:** a new service account with the name of a deleted one is a different identity with a new unique ID and none of the old bindings. The module creates all bindings again. Bindings of the deleted account remain in IAM policies as `deleted:serviceAccount:...?uid=...` for up to 60 days; they grant nothing. Within 30 days the deleted account could be undeleted, but not while a new account with the same name exists.
- **Secrets:** deleting a secret deletes all its versions immediately and irreversibly. A rebuilt installation therefore gets new secret values from `generate-secrets.sh`; together with the new, empty database that is consistent.
- **Database grant:** the new database user needs the grant again. Run the full sequence from stage 1.

## Troubleshooting

- **Weldall started before the grant** (log: `P3018`, `permission denied for database weldall`; later starts stop with `P3009`). While the database is still empty: delete and recreate the database, run the grant, start a new revision:

  ```sh
  gcloud sql databases delete weldall --instance "$INSTANCE" --project "$PROJECT" --quiet
  terraform apply   # recreates the database
  "$SCRIPTS/grant-database.sh" --project "$PROJECT" --instance "$INSTANCE"
  gcloud run services update weldall --region "$REGION" --project "$PROJECT" --update-labels restart="$(date +%s)"
  ```

  The label change only forces a new revision. Run `terraform apply` afterwards; it removes the label again (one more revision), and `terraform plan` is empty after that.
- **Stage 2 fails with `Image 'mirror.gcr.io/seibertgroup/weldall:X.Y.Z' not found`** although the tag exists on Docker Hub: Cloud Run pulls Docker Hub images through Google's mirror `mirror.gcr.io`. No container started, so no migration ran. Terraform marks the service as tainted and replaces it on the next `terraform apply`. With `deletion_protection = true`, Terraform refuses to delete the tainted service; set it to `false` for that one apply (the service holds no data) and back to `true` afterwards. Check that the tag exists for `linux/amd64`.

  A second apply is not always enough. In one test the error was transient (0.8.0, second apply succeeded). In another, on the day 0.11.0 was released, four applies over eight minutes failed with the same error; test services showed that 0.10.0 and 0.11.0 were "not found" through the mirror while 0.9.0 and `nginx:1.27` were pulled. The cause is not known; presumably it affects every new tag that Cloud Run has not pulled before (not verified). What worked was an Artifact Registry remote repository for Docker Hub in the project:

  ```sh
  gcloud services enable artifactregistry.googleapis.com --project "$PROJECT"
  gcloud artifacts repositories create dockerhub --project "$PROJECT" --location "$REGION" \
    --repository-format docker --mode remote-repository --remote-docker-repo DOCKER-HUB
  ```

  Then set `weldall_image = "REGION-docker.pkg.dev/PROJECT/dockerhub/seibertgroup/weldall"` and apply. The revision got the same digest as the Docker Hub tag. In the test, Cloud Run pulled from the repository without any additional role being granted (repository in the same project as the service). The repository is not managed by this module and survives `terraform destroy`.

  On an upgrade the same error leaves the old revision serving, and a second `terraform apply` reports no changes because the service already names the new tag. Force a new revision with the same image, then apply once more to remove the metadata `gcloud` adds. For 0.12.0 this worked a few minutes after the failed apply:

  ```sh
  gcloud run services update weldall --region "$REGION" --project "$PROJECT" \
    --container weldall --image docker.io/seibertgroup/weldall:X.Y.Z
  ```
- **Proxy log shows `403` or `failed to get instance`:** the roles of `weldall-run` are not effective yet. Wait a few minutes and create a new revision.
- **`password authentication failed` for `weldall-run@PROJECT.iam`:** check the instance flag `cloudsql.iam_authentication`, the role `roles/cloudsql.instanceUser` and the user name in `POSTGRES_URL`. Do not add a password.
- **`grant-database.sh` reports that your database user already exists:** an earlier run did not clean up. Delete the user with `gcloud sql users delete EMAIL --instance "$INSTANCE"` and run the script again.

## What this module deliberately does not do

- **Generate or store secret values.** See stage 2; values never enter the Terraform state.
- **Run the database grant.** It needs a SQL session; doing it in Terraform would need either a password, a network path from the Terraform runner to the database, or a `local-exec` with the `gcloud` beta component on the runner.
- **Cloud Armor, CDN, IPv6, a domain for the discovery proxy, or a load balancer you operate yourself.** With `domain`, the module builds exactly one IPv4 load balancer for Weldall; without it, Weldall uses its `run.app` URL.
- **Private IP, VPC, Private Service Connect.** The Auth Proxy connects to the public IP of the instance over TLS 1.3, without authorized networks. Note that the Auth Proxy does not work with context-aware access combined with IAM database authentication.
- **High availability.** Weldall runs as exactly one instance (part of the replay protection lives in process memory), and the instance uses zonal availability.
- **Pin the Weldall image by digest or manage a mirror.** Cloud Run pulls the image and pins its digest per revision. By default it pulls the public Docker Hub image; `weldall_image` can point to a registry you operate, such as an Artifact Registry remote repository, which you create outside this module.
- **Grant `cloudsqlsuperuser` to the Weldall database user.** It owns only what its migrations create.
- **Back up beyond Cloud SQL's automated backups,** or export data before destroy.
