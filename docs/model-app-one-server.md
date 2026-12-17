# Model app on one server

After this, people use language models in the Weldall client without a key of their own. The model app runs next to Weldall from [`compose/weldall-server`](../compose/weldall-server/README.md), holds the provider's API key and passes model calls through. The example provider is SeibertGPT; any OpenAI-compatible API works.

Weldall must be installed and people must be able to sign in. The rules for a coding agent in that README apply here too; they cover `model-app.env` in the same way as `.env`.

## 1. Host name and API key (Person)

- A second DNS record, for example `models.example.com`, that points to the same server. Clients store this address, so choose the final name now.
- An API key of the provider. Everyone's calls go through this one key and share its limits, so choose a plan that fits the number of people. At SeibertGPT the number of parallel requests matters most; further requests wait and are then refused with `429`.

## 2. Prepare

Copy the current repository to the server as in [Install](../compose/weldall-server/README.md#2-install); `.env` and `backups/` stay. Then on the server:

```sh
cd /opt/weldall-stack/compose/weldall-server
./backup.sh
./setup-model-app.sh models.example.com
```

The script creates the database `model_app` with its own user, writes fresh keys to `model-app.env`, and adds the model app to `.env`. It prints no secret and runs only once. It also writes:

- `model-providers.json`: the providers and models. For SeibertGPT, set `contextLimit` to the context window of your plan. `supportsVision` is `false`; turn it on only after a call with an image worked. The fields are described in the [model app's README](https://github.com/seibert-external/weldall-model-app#configuration).
- `weldall-config/model-app.yml`: the model app's registration for Weldall, with public keys only.

**Person:** on the server, enter the API key. It is not shown and does not end up in the shell history:

```sh
read -rs -p 'API key: ' key && printf "MODEL_APP_PROVIDER_SEIBERTGPT_API_KEY='%s'\n" "$key" >> model-app.env; unset key
```

For another provider, replace `SEIBERTGPT` with its `id` from `model-providers.json`, in upper case and with `_` for `-`.

## 3. Start

```sh
docker compose up -d --wait
curl -fsS https://models.example.com/health
curl -s -o /dev/null -w '%{http_code}\n' https://models.example.com/api/models
```

The answers are `{"status":"ok"}` and `401`, because nobody is signed in. If the model app does not start, `docker compose logs model-app` names the variable that is missing or wrong, never its value. `/health` does not check the database; `docker compose logs model-app` must not show `usage_write_failed`.

**Person:** store a copy of `model-app.env` and the new `.env` in the password manager.

## 4. Register in Weldall

The registration is applied with the Weldall CLI from a computer, not from the server. Skip the first two steps if you already keep Weldall's configuration as code.

1. Create a key pair for the CLI in a folder outside any repository:

   ```sh
   mkdir -p ~/.weldall-iac && cd ~/.weldall-iac
   node -e '
     const { generateKeyPairSync } = require("node:crypto");
     const { writeFileSync } = require("node:fs");
     const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
     writeFileSync("private.jwk", JSON.stringify(privateKey.export({ format: "jwk" })), { mode: 0o600, flag: "wx" });
     writeFileSync("public.jwk", JSON.stringify(publicKey.export({ format: "jwk" })));'
   ```

   **Person:** in Weldall, under **Administration > Machine clients > Register machine**, enter the client ID `iac`, a name, the key ID `iac-1`, the content of `public.jwk` and the scope `weldall:iac`. This key can change Weldall's whole configuration; never print `private.jwk`.

2. Install the CLI in the version of your [stack manifest](../manifest/README.md) (`cli`) and create a workspace in a new, private git repository:

   ```sh
   npm install --global @weldall/cli@X.Y.Z
   mkdir -p ~/weldall-config && cd ~/weldall-config && git init
   weldall init --name example --issuer https://weldall.example.com
   ```

3. Copy the registration from the server into the workspace:

   ```sh
   scp root@SERVER:/opt/weldall-stack/compose/weldall-server/weldall-config/model-app.yml weldall/
   ```

4. Tell the clients where the models are. Add to `weldall.yml`:

   ```yaml
   cli:
     logoUrl: ""
     policy:
       version: 1
       modelAccess:
         app: https://models.example.com
   ```

   This block replaces the logo and the default client policy set under Administration. If you set either there, carry the values over first.

5. Look at the plan, then apply it:

   ```sh
   export WELDALL_M2M_CLIENT_ID=iac WELDALL_M2M_KID=iac-1
   export WELDALL_M2M_PRIVATE_JWK="$(cat ~/.weldall-iac/private.jwk)"
   export WELDALL_M2M_PUBLIC_JWK="$(cat ~/.weldall-iac/public.jwk)"
   weldall plan
   weldall up
   ```

   `weldall up` asks before it applies. An agent has no terminal for that: it shows the person the plan and runs `weldall up --yes` only after their approval.

   On a new workspace the plan creates one scope, one resource and one machine client and updates `cli.default`. Commit the workspace, including `weldall.lock.yml`; it holds no secrets.

## 5. Give access and check

**Person:** under **Administration > Email assignments**, give `model-app:use` to the people who may use the models. Then, signed in with the CLI as one of them:

```sh
weldall config set-issuer https://weldall.example.com
weldall login
weldall request --scope model-app:use https://models.example.com/api/models
```

The answer lists the models. Then open the Weldall client, sign in and send a chat message.

## Operation

- **Change models or providers:** edit `model-providers.json`, then `docker compose up -d --wait --force-recreate model-app`.
- **Limit use:** add `MODEL_APP_DAILY_TOKEN_LIMIT=2000000` to `model-app.env`, the most tokens one person may use per day, and run the same command.
- **Backup and restore:** `backup.sh` also dumps `model_app`, which holds audit events and usage records. `restore.sh` restores the database named in the file name. On a rebuilt server, put `.env` and `model-app.env` back, start, then restore both dumps.
- **Upgrade:** Weldall first, as in [Upgrade and roll back](../compose/weldall-server/README.md#upgrade-and-roll-back), then `MODEL_APP_IMAGE` in `.env` in the same way. Running model calls are cut off when the model app restarts.

## Tested

Locally, with Weldall 0.22.1, model app 0.2.0 and CLI 0.34.0: preparation, start, the registration with `weldall up`, the model app's own login at Weldall, backup and restore of both databases, also into an empty PostgreSQL. Not tested yet: a signed-in person, a model call to SeibertGPT, and a public server.
