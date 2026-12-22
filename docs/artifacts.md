# Artifacts

After this, people and their agents publish pages, boards and presentations and share them. People open them in the browser and sign in at your identity provider; agents use them through Weldall with the rights of the person. It works on Google Cloud, on one server and on Coolify.

**No stack version contains artifacts yet**, because its image is not published. Until a [manifest](../manifest/README.md) lists it, the steps below stop with a message that says so. That manifest has Weldall 0.28.0 or newer, which artifacts needs; upgrade Weldall first.

The rules for a coding agent in the README of your installation apply here too. They cover `artifacts.env` in the same way as `.env`.

## 1. Addresses and login app (Person)

Artifacts has two addresses: one for people and agents, and one that only shows what people upload, apart from their logins. Shared links contain the first, so choose the final names now.

- **One server and Coolify:** two DNS records that point to the server, for example `artifacts.example.com` and `artifacts-render.example.com`.
- **Google Cloud:** `https://weldall-artifacts-NUMBER.REGION.run.app` and `https://weldall-artifacts-render-NUMBER.REGION.run.app`; `gcloud projects describe PROJECT --format='value(projectNumber)'` prints the number. Own domains are not supported there yet.

Register a login app at the identity provider that people use for Weldall, separate from Weldall's own, with the redirect URI `https://artifacts.example.com/auth/callback`. A person is recognized by the e-mail address, which must be the same in both.

- **Microsoft Entra ID:** steps 1 to 4 of [How to: Entra ID](https://docs.weldall.ai/entra-id/) with this redirect URI. The optional claims `email`, `xms_edov` and `acct` in the ID token are required. Guests cannot sign in. Issuer: `https://login.microsoftonline.com/<tenant-id>/v2.0`, tenant ID in lowercase.
- **Google Workspace:** a client as in [Sign in to Weldall with Google](google-workspace.md#sign-in-to-weldall-with-google), with this redirect URI. Issuer: `https://accounts.google.com`. Your mail domains are required.
- **Another OpenID Connect provider:** it must send `email` and `email_verified: true`. Set your mail domains if people can register there themselves.

## 2. Install

### On Google Cloud

In `terraform/weldall`, in a new environment as well as in one that already runs. Set `artifacts = true` and `artifacts_oidc` in `terraform.tfvars`, outside Germany also `artifacts_time_zone`, then:

1. `terraform apply` builds the secrets and the database.
2. `./run.sh prepare` generates the keys and prepares the database. Existing keys stay. In an environment that already runs it also repeats the database grants of the other parts, which changes nothing, and for each grant it allows Cloud SQL's Data API for a moment.
3. **Person:** enter the client secret: `gcloud secrets versions add artifacts-oidc-client-secret --project PROJECT --data-file=-`, paste, then Ctrl-D.
4. Set `artifacts_deploy_services = true`, in a new environment together with `deploy_services = true`, and run `terraform apply`. The main service starts first; it sets up the tables and lets the render service read the ones it shows, but no logins.
5. Check. Both answer `{"status":"ok"}`:

   ```sh
   for url in $(terraform output -json stack | jq -r '.artifacts | .url, .render_url'); do curl -fsS "$url/health"; echo; done
   ```

**After the first deployment, check the client address.** Artifacts limits requests without a login per address, and takes it from the header Cloud Run adds. Google does not document that header exactly. If people without a login get `429` although they do little, they share one limit.

### On one server

Copy the current repository to the server as in [Install](../compose/weldall-server/README.md#2-install). Then on the server, with your mail domains, separated by commas, as the last argument:

```sh
cd /opt/weldall-stack/compose/weldall-server
./backup.sh
./setup-artifacts.sh artifacts.example.com artifacts-render.example.com \
  'https://login.microsoftonline.com/<tenant-id>/v2.0' '<client-id>' example.com
```

The script creates the database, writes keys and login app to `artifacts.env`, adds artifacts to `.env` and writes the registration for Weldall to `weldall-config/artifacts.yml`. It prints no secret and runs only once.

**Person:** enter the client secret, then store a copy of `artifacts.env` and the new `.env` in the password manager:

```sh
read -rs -p 'Client secret: ' key && printf "ARTIFACTS_OIDC_CLIENT_SECRET='%s'\n" "$key" >> artifacts.env; unset key
```

Start and check. Both addresses answer `{"status":"ok"}`; if artifacts does not start, `docker compose logs artifacts` names the variable that is missing or wrong.

```sh
docker compose up -d --wait
curl -fsS https://artifacts.example.com/health https://artifacts-render.example.com/health
```

### On Coolify

1. On your computer, in `compose/coolify`:

   ```sh
   ./setup.sh artifacts artifacts.example.com weldall.example.com artifacts-render.example.com
   ```

   This writes `artifacts.env` and `artifacts.yml`, the registration for Weldall.

2. **Person:** create an application as in [step 3 of the Coolify guide](../compose/coolify/README.md#3-create-the-application-person), with the compose location `/compose/coolify/artifacts.yaml`, the content of `artifacts.env`, and for the service `artifacts` the domains `https://artifacts.example.com:8790,https://artifacts-render.example.com:8790`. Fill in the `ARTIFACTS_OIDC_` variables and `ARTIFACTS_ALLOWED_EMAIL_DOMAINS` before deploying.
3. Check both addresses with `/health` as above. Artifacts and Weldall must also reach each other at their public addresses. In the **Terminal** of the container `artifacts`, and then of `weldall` with `https://artifacts.example.com/health` instead, this prints `200`:

   ```sh
   node -e 'fetch(process.argv[1]).then((r) => console.log(r.status), (e) => console.log(String(e.cause ?? e)))' https://weldall.example.com/.well-known/openid-configuration
   ```

4. Add the backup task with `artifacts` in place of `weldall`. The same replacement applies to a restore.

## 3. Register in Weldall

In the [configuration repository](weldall-config.md):

1. Copy the registration to `weldall/`: `artifacts.yml` from `./run.sh config DIR` on Google Cloud, from `weldall-config/` on the server or from `compose/coolify/`. Keep the key `artifacts`, with which the names of the skills start, and all four scopes, even one that nobody gets: with a scope missing, clients show none of the tools of artifacts.
2. Give people the scopes in `weldall/access.yml`:

   | Scope | Allows |
   |---|---|
   | `artifacts:read` | open artifacts through an agent |
   | `artifacts:write` | create and change them through an agent |
   | `artifacts:publish` | share with a group of the company directory, such as an Entra ID group; needs a [group provider](https://docs.weldall.ai/entra-id/#grant-scopes-to-entra-id-groups) in Weldall |
   | `artifacts:link` | share through an open link that works without login |

3. Plan, approval, apply and commit as in [Apply](weldall-config.md#3-apply).

**Until someone has `artifacts:link`, nobody can open a link for everyone**, neither in the browser nor through an agent. This holds on Google Cloud, on one server and on Coolify. Inviting people by e-mail works without it. To allow it for a person, add the scope and apply again:

```yaml
emailAssignments:
  alice:
    email: alice@example.com
    scopes:
      - weldall:login
      - artifacts:read
      - artifacts:write
      - artifacts:link
```

**Person:** open the first address and sign in. Then, on the same computer, this lists the person's artifacts, at first none:

```sh
weldall request --scope artifacts:read https://artifacts.example.com/api/agent/shares
```

## Operation

- **Content expires:** artifacts deletes what nobody has touched for 90 days. Change that with `artifacts_retention_days`, or with `ARTIFACTS_RETENTION_DAYS`. On one server, variables go into `artifacts.env`; on Coolify, into the application's variables.
- **Time zone and language:** dates are shown for `Europe/Berlin`, and the interface is English when a browser asks for neither English nor German. Change that with `artifacts_time_zone` and `artifacts_default_locale`, or with `ARTIFACTS_TIME_ZONE` and `ARTIFACTS_DEFAULT_LOCALE`.
- **Size:** the main service runs as one instance. On Google Cloud it takes up to 1,000 open pages and requests at the same time.
- **Database connections** on Google Cloud: up to 18, and 36 during an update. The 25 of `db-f1-micro` are too few.
- **Encryption key:** agents can leave a webhook on an artifact. Its address and secret are stored encrypted with `ARTIFACTS_DATABASE_KEY`, which the installation creates once; later runs keep it. Keep it apart from the database backups, or it protects nothing. If it is lost, set a new one: only the webhooks stop, and the agents leave them again.

  To replace it, artifacts needs the old key once more as `ARTIFACTS_DATABASE_PREVIOUS_KEY`, until its log says `resealed`; without webhooks there is no such line. On one server and on Coolify, set both variables and restart. On Google Cloud:

  ```sh
  old=$(gcloud secrets versions list artifacts-encryption-key --project PROJECT --filter='state=ENABLED' --limit=1 --format='value(name)')
  openssl rand -hex 32 | gcloud secrets versions add artifacts-encryption-key --project PROJECT --data-file=-
  gcloud run services update weldall-artifacts --project PROJECT --region REGION \
    --container artifacts --update-secrets "ARTIFACTS_DATABASE_PREVIOUS_KEY=artifacts-encryption-key:$old"
  terraform apply # after that: takes the old key out again
  ```

### Upgrade

Take a backup: `./backup.sh` on one server, the backup task on Coolify. On Google Cloud, back up the instance `weldall-db`, or the one in `instance_name`, and with `separate_parts_instance` also `INSTANCE_NAME-parts`:

```sh
gcloud sql backups create --instance weldall-db --project PROJECT --description "before stack X"
gcloud sql backups create --instance weldall-db-parts --project PROJECT --description "before stack X" # only with separate_parts_instance
```

Then upgrade Weldall first and artifacts last; elsewhere than on Google Cloud, set `ARTIFACTS_IMAGE` like `WELDALL_IMAGE`. If the registration in Weldall lacks one of the scopes in step 3, add it there before the new version starts. On Google Cloud, a board that was open can stay connected to the old version for up to an hour and miss what others change: ask people to reload open boards.

### Go back to an earlier version

Only with the backup from before the upgrade, and in a maintenance window: an older version on the newer database can refuse every login. Everything people created since the backup is lost.

- **Google Cloud:** set the earlier `stack_version` and apply, then restore the backup, in the order of [Rollback](../terraform/weldall-server/README.md#rollback). The earlier `stack_version` takes Weldall and all parts back. With `separate_parts_instance`, back up both instances before the upgrade and restore both, Weldall's and `INSTANCE_NAME-parts`. `$INSTANCE` in that guide is Weldall's instance; repeat the restore with `weldall-db-parts`, or your `instance_name` with `-parts`. Until both services run in the earlier version, shared pages can stay empty.
- **One server:** set the earlier `ARTIFACTS_IMAGE`, then `./restore.sh` with the dump `artifacts-...`. Only artifacts is reset.
- **Coolify:** as in [Upgrade and roll back](../compose/coolify/README.md#upgrade-and-roll-back), in the application of artifacts.

### Switch off

**Pause.** All data stays.

- **Google Cloud:** apply `deletion_protection = false` first, then `artifacts_deploy_services = false`, which deletes the two services and nothing else. Then set `deletion_protection` back; it also protects the databases and the other services.
- **One server:** `docker compose stop artifacts`. The next `docker compose up -d` or `restore.sh` starts it again. To keep it off, take `:compose.artifacts.yaml` out of `COMPOSE_FILE` in `.env` and run `docker compose up -d --remove-orphans`.
- **Coolify:** stop the application.

**Remove for good.** This **deletes everything people created, and the keys**. Export what is still needed before, and remove the registration in Weldall afterwards.

- **Google Cloud:** apply `deletion_protection = false` first, then `artifacts = false`, which deletes the services, the database and all secrets. Then set `deletion_protection` back.
- **One server:** keep it off as above, then delete `artifacts.env`, `weldall-config/artifacts.yml` and the `ARTIFACTS_` lines in `.env`, and drop the database. `backup.sh` deletes the dumps after 14 days.

  ```sh
  docker compose exec postgres psql -U weldall -d postgres -c 'DROP DATABASE artifacts' -c 'DROP ROLE artifacts'
  ```
- **Coolify:** delete the application. That also deletes its volumes with the database and the dumps.

## Tested

`terraform test` against a mocked Google provider. Locally, with an unpublished development build of artifacts and Weldall 0.28.0: the installation on one server with both addresses, backup and restore, and the two services of Google Cloud as containers with the module's settings and the render service's reduced database rights. Not tested yet: the published image, Google Cloud, Coolify, a login at a real identity provider, and `weldall up` with the registration.
