# Weldall on one server

Runs the Weldall server on one Linux server, for example a virtual machine at Hetzner: Docker Compose with Weldall, PostgreSQL and Caddy, which obtains the HTTPS certificate. The [model app](../../docs/model-app-one-server.md) can be added later. The registry is not part of it yet; for that use [`terraform/weldall-stack`](../../terraform/weldall-stack/README.md) on Google Cloud.

You operate the server yourself: operating system updates, backups and monitoring.

## For a coding agent

Work through the steps in order and check each one before the next. Ask the person for the steps marked **Person**.

- Never print `.env` or read it into the chat. `cut -d= -f1 .env` shows the names only. `docker compose config` and `docker inspect` print the values too; `docker compose config --quiet` only validates.
- The person types client secrets and the setup token directly into the browser. Never ask for them in the chat.
- Never change or delete `.env` after Weldall has started, except the image lines for an upgrade. Never run `docker compose down -v`, which deletes the database, and never delete this folder: it holds `.env` and the dumps.

## 1. Server and DNS (Person)

- An **x86-64** server with a current Debian or Ubuntu. ARM servers do not work, because the image is built for `linux/amd64` only. Without users, the three containers used about 300 MB of memory; 4 GB leaves room for the operating system and upgrades.
- The provider's firewall: ports 80 and 443 open, SSH only from your own addresses. `ufw` on the server does not cover ports published by Docker.
- A DNS record for the host name, for example `weldall.example.com`, that points to the server. Clients and services store this address, so choose the final name now.
- The provider's server backups turned on.

## 2. Install

On the server, as `root`: install [Docker Engine with the Compose plugin](https://docs.docker.com/engine/install/), then copy this repository to `/opt/weldall-stack`. The repository is private; from a computer with access, `git archive HEAD | ssh root@SERVER 'mkdir -p /opt/weldall-stack && tar -x -C /opt/weldall-stack'` copies it without putting GitHub credentials on the server.

```sh
cd /opt/weldall-stack/compose/weldall-server
./setup.sh weldall.example.com
docker compose up -d --wait
```

`setup.sh` writes `.env` with the domain, the Weldall image of the newest [stack version](../../manifest/README.md) and fresh secrets. It prints no secret and never overwrites `.env`.

Check:

```sh
docker compose logs weldall | grep -i migrations
curl -fsS https://weldall.example.com/.well-known/openid-configuration
```

The log says `All migrations have been successfully applied.`, and the JSON's `issuer` is your URL. The certificate can take a minute. If it is still missing, check DNS and port 80, then `docker compose logs caddy`.

**Person:** store a copy of `.env` in the password manager. Without its keys, the credentials in a database backup cannot be read.

## 3. Login and first administrator (Person)

1. Register the login app at your identity provider. For Microsoft: [How to: Entra ID](https://docs.weldall.ai/entra-id/). For Google: [Sign in to Weldall with Google](../../docs/google-workspace.md#sign-in-to-weldall-with-google). The redirect URI is `https://weldall.example.com/api/auth/callback/00000000-0000-4000-8000-000000000001`.
2. Open `https://weldall.example.com/setup` and fill in the form, see [How to: Run the installer](https://docs.weldall.ai/installer/). The operator setup token is `WELDALL_SETUP_TOKEN` in `.env`.

## 4. Configuration repository

Follow [Weldall configuration as code](../../docs/weldall-config.md). It gives people the right to sign in and is the base for the next steps.

## 5. Nightly backup

```sh
echo '15 2 * * * root /opt/weldall-stack/compose/weldall-server/backup.sh' > /etc/cron.d/weldall-backup
./backup.sh
```

`backup.sh` writes one dump per database to `backups/` and deletes dumps older than 14 days. The dumps are on the same server; the provider's server backups are the copy elsewhere. Those also contain `.env`, so protect them like the keys. Try `./restore.sh backups/weldall-TIME.dump` once before people use Weldall.

## 6. Microsoft 365 or Google Workspace

See [Connect Microsoft 365](../../docs/microsoft-365.md) or [Connect Google Workspace](../../docs/google-workspace.md).

## 7. Models

See [Model app on one server](../../docs/model-app-one-server.md).

## Upgrade and roll back

1. Run `./backup.sh` and note the file. Keep the old value of `WELDALL_IMAGE`.
2. Copy the repository over the existing folder as in step 2 of the installation. `.env` and `backups/` stay. This also brings newer versions of Caddy and PostgreSQL.
3. Set `WELDALL_IMAGE` in `.env` to image, version and digest from the new manifest, in the form `docker.io/seibertgroup/weldall:X.Y.Z@sha256:...`. Read the manifest's `upgrade-notes`.
4. `docker compose up -d --wait`, then the checks from the installation.

To roll back, set `WELDALL_IMAGE` to the old value first, then run `./restore.sh` with the dump from before the upgrade. The old image alone is not enough, because the database keeps the new schema.

## Tested

Locally: installation from zero, dump, upgrade from Weldall 0.19.0 to 0.22.0, rollback with restore. Not tested yet: a public server with a real certificate, the cron job, and the installer on such a server.
