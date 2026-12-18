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

- `model-providers.json`: the providers and models. For SeibertGPT, set `contextLimit` to the context window of your plan. `supportsVision` is `false`; turn it on only after a call with an image worked. The fields:
  - Provider: `id` (1 to 32 lower-case letters, digits or `-`, starting with a letter; also part of the key's variable name), `type` (`openai` for any OpenAI-compatible endpoint), optionally `displayName`, `baseUrl` (the URL an OpenAI client takes, with the version path, https, no trailing slash, for example `https://<resource>.openai.azure.com/openai/v1` or `https://bedrock-mantle.<region>.api.aws/v1`) and `models`.
  - Model: `id` (the `model` value the provider expects), `displayName`, `supportsVision`, `contextLimit` (tokens) and optionally `maxOutputTokens`, the most output tokens one call may ask for, from the model card or lower. Without it the client uses its own default, often 4096.
  - Optionally `scope` per model: then only people who also hold this scope get the model. For each such scope, create it, attach it to the model app's resource and grant it, in the configuration repository. Without the attachment the model app answers `503 weldall_refused`.
  - List only models the endpoint actually serves. Keys that expire are not supported.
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

This needs the configuration repository from [Weldall configuration as code](weldall-config.md). In that repository:

1. Copy the registration from the server:

   ```sh
   scp root@SERVER:/opt/weldall-stack/compose/weldall-server/weldall-config/model-app.yml weldall/
   ```

2. Tell the clients where the models are. Under `cli.policy` in `weldall.yml`:

   ```yaml
   modelAccess:
     app: https://models.example.com
   ```

3. Give `model-app:use` to the people who may use the models: add it to their `scopes` in `weldall/access.yml`.

4. Plan, approval, apply and commit as in [Apply](weldall-config.md#3-apply). The plan creates one scope, one resource and one machine client, and updates `cli.default` and the people's assignments.

## 5. Check

As one of these people, on their computer:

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
