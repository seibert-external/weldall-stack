# Weldall on Coolify

Runs Weldall, and optionally the model app, on an existing [Coolify](https://coolify.io) server. Coolify's proxy obtains the certificates and routes the domains; no other port is opened. Without Coolify, use [`compose/weldall-server`](../weldall-server/README.md).

Know before you start:

- **Who can read the keys:** Coolify's administrators, and everyone with root access to the server, can read all of Weldall's secrets and its database. Weldall holds the access to the company's systems, so use a Coolify whose administrators may have that access. Otherwise give Weldall a server of its own.
- **Deleting deletes the data:** deleting an application in Coolify also deletes its volumes, with the database and the local dumps, unless you clear that option. Keep **Delete unused volumes** off in the server's Docker cleanup.
- **x86-64 only:** the images are built for `linux/amd64`. ARM servers do not work.

## For a coding agent

Work through the steps in order and check each one before the next. Ask the person for the steps marked **Person**.

- Never print `weldall.env`, `model-app.env` or `artifacts.env` or read them into the chat. `grep -v '^#' weldall.env | cut -d= -f1` shows the names only. `docker inspect`, `docker compose config`, `env` in a container and Coolify's API can show the values too.
- The person pastes the variables into Coolify and types the API key and the setup token directly into the browser. Never ask for them in the chat.
- Never change or delete the variables after Weldall has started, except the image for an upgrade. Never delete the applications or their volumes, and never run `setup.sh` again for an existing installation.

## 1. Prepare (Person)

- A DNS record for the host name, for example `weldall.example.com`, that points to the Coolify server. Clients and services store this address, so choose the final name now.
- Coolify reads this repository as a public repository. If you use a private copy instead, give Coolify read access through the GitHub App or a read-only deploy key. Never put a token in the repository URL.

## 2. Generate the variables

On your computer, with Docker running, in a checkout of this repository:

```sh
cd compose/coolify
./setup.sh weldall weldall.example.com
```

`setup.sh` writes `weldall.env` with the domain, the Weldall image of the newest [stack version](../../manifest/README.md) and fresh secrets. It prints no secret and never overwrites the file.

## 3. Create the application (Person)

1. In Coolify, add a new resource from this repository with the build pack **Docker Compose** and the compose location `/compose/coolify/weldall.yaml`.
2. Under **Environment Variables > Developer view**, replace everything in the box for production with the content of `weldall.env` and save. The `# coolify:` lines make every variable literal and runtime-only. Check that in the normal view; if your Coolify version ignored the lines, set it for each variable. Nothing is built here, so no secret belongs in the build.
3. Set the domain of the service `weldall` to `https://weldall.example.com:3000`. `3000` is the port inside the container; people use the address without it.
4. Turn **Auto deploy** off, so that a change in this repository does not restart Weldall. Leave **Connect to predefined network** off.
5. Deploy.
6. Store `weldall.env` in the password manager, then delete it from the computer. Without its keys, the credentials in a database backup cannot be read.

Check:

```sh
curl -fsS https://weldall.example.com/.well-known/openid-configuration
```

The JSON's `issuer` is your URL, and the log of `weldall` in Coolify says `All migrations have been successfully applied.`

Then set up the login and the first administrator as in [step 3 of the one-server guide](../weldall-server/README.md#3-login-and-first-administrator-person). `WELDALL_SETUP_TOKEN` is in the password manager.

## 4. Configuration repository

Follow [Weldall configuration as code](../../docs/weldall-config.md). It gives people the right to sign in and is the base for the next steps.

## 5. Nightly backup

Add a **Scheduled Task** to the application, with the container `postgres` and the frequency `15 2 * * *`:

```sh
umask 077; f=/backups/weldall-$(date -u +%Y%m%dT%H%M%SZ).dump; pg_dump -U weldall -d weldall -Fc -f "$f.part" && mv "$f.part" "$f" && find /backups -name "*.dump*" -mtime +14 -delete
```

Run it once with **Execute now**. The dumps lie in the volume `backups` on the same server. For a copy elsewhere, add a storage backup of that volume under **Backups**, scheduled after the dump, with an S3 or SFTP storage.

To restore, open the **Terminal** of the container `postgres`. Everything written since the dump is lost. A broken dump stops before the live database is touched.

```sh
db=weldall
file=/backups/weldall-TIME.dump
dropdb -U $db --if-exists ${db}_new &&
createdb -U $db ${db}_new &&
pg_restore -U $db -d ${db}_new --exit-on-error "$file" &&
dropdb -U $db --if-exists ${db}_old &&
psql -U $db -d template1 -v ON_ERROR_STOP=1 \
  -c "ALTER DATABASE $db ALLOW_CONNECTIONS false" \
  -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '$db'" \
  -c "ALTER DATABASE $db RENAME TO ${db}_old" \
  -c "ALTER DATABASE ${db}_new RENAME TO $db"
```

Then restart the application in Coolify. The replaced database stays as `weldall_old` until the next successful restore. Try this once before people use Weldall.

## 6. Microsoft 365 or Google Workspace

See [Connect Microsoft 365](../../docs/microsoft-365.md) or [Connect Google Workspace](../../docs/google-workspace.md).

## 7. Model app (optional)

It gives people language models in the Weldall client through one API key, for example of SeibertGPT. It is a second application in Coolify with its own database, so it never gets Weldall's secrets. You need a second DNS record, for example `models.example.com`, and the API key; its plan and limits are shared by everyone.

1. Generate the variables, with the model app's host name first:

   ```sh
   ./setup.sh model-app models.example.com weldall.example.com
   ```

   This writes `model-app.env` and `model-app.yml`, the registration for Weldall with public keys only.

2. **Person:** repeat step 3 with the compose location `/compose/coolify/model-app.yaml`, the content of `model-app.env` and the domain `https://models.example.com:3003` for the service `model-app`. Before deploying, enter the API key in `MODEL_APP_PROVIDER_SEIBERTGPT_API_KEY`; without it the model app does not start, and its log names the variable. `MODEL_APP_PROVIDERS` lists the models; set `contextLimit` to the context window of your plan.

3. Check:

   ```sh
   curl -fsS https://models.example.com/health
   curl -s -o /dev/null -w '%{http_code}\n' https://models.example.com/api/models
   ```

   The answers are `{"status":"ok"}` and `401`. The model app must also reach Weldall at its public address. In the **Terminal** of the container `model-app`, this prints `200`:

   ```sh
   node -e 'fetch(process.env.WELDALL_ISSUER + "/.well-known/openid-configuration").then((r) => console.log(r.status), (e) => console.log(String(e.cause ?? e)))'
   ```

   If it fails although the address works from outside, the server cannot reach its own public address. This can happen behind a router or a strict firewall and has to be solved there.

4. Register the model app and give people access as in steps [4 and 5 of the model app guide](../../docs/model-app-one-server.md#4-register-in-weldall). Instead of copying the registration from a server, copy `model-app.yml` from this folder into the workspace's `weldall/`.

5. Add the backup task to this application too, with `model_app` in place of `weldall`. The same replacement applies to a restore.

For a provider other than SeibertGPT, change `MODEL_APP_PROVIDERS` and add its key as the variable `MODEL_APP_PROVIDER_<ID>_API_KEY`, with the provider's `id` in upper case and `_` for `-`. Coolify passes it to the container without a change to the compose file.

## 8. Artifacts (optional)

A third application with its own database, see [Artifacts](../../docs/artifacts.md#on-coolify).

## Upgrade and roll back

1. Run the backup task and note the file. Keep the old value of `WELDALL_IMAGE`.
2. Set `WELDALL_IMAGE` to image, version and digest from the new manifest, in the form `docker.io/seibertgroup/weldall:X.Y.Z@sha256:...`. Read the manifest's `upgrade-notes`.
3. Redeploy, then repeat the checks from step 3. This also takes over changes to the compose file.
4. Upgrade the model app after Weldall, in the same way with `MODEL_APP_IMAGE`.

To roll back, set the old image and redeploy first, then restore the dump from before the upgrade and restart. The other way round, the restart runs the new image, which upgrades the restored database again. The old image alone is not enough, because the database keeps the new schema.

## Tested

Locally, with Weldall 0.22.1 and model app 0.2.0, on a Docker server set up like Coolify (Traefik, one network per application, the variables read with Coolify's own code): start of both applications, HTTPS routing, the model app's path to Weldall through the server's own address, backup, restore, a broken dump. Not tested yet: a real Coolify, its forms, scheduled tasks and storage backups, a real certificate, an upgrade, a signed-in person and a model call.
