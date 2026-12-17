# Connect Microsoft 365

After this, people read their Microsoft 365 mail, calendar and files through Weldall, each with their own account and rights. Weldall keeps the Microsoft credentials; neither the client nor the agent sees them. This works the same on every installation, one server or Google Cloud. Reference: [Connectors](https://docs.weldall.ai/connectors/#set-up-microsoft-365).

Start read-only. Writing can follow later; people then reconnect once.

This uses the configuration repository from [Weldall configuration as code](weldall-config.md). A coding agent can guide through step 1, prepare step 2 and run step 3 with the person, who signs in. The person types the client secret directly into Weldall. Agents never ask for it in the chat.

## 1. App registration (Entra administrator)

In the [Microsoft Entra admin center](https://entra.microsoft.com), create a **second** app registration, separate from the login app:

- **Single tenant only**, platform **Web**, redirect URI `https://weldall.example.com/api/connectors/microsoft/callback`
- a client secret; note its expiry (at most 24 months) and renew it in Entra and Weldall before then
- these **delegated** Microsoft Graph permissions, and no others:
  - always: `openid`, `profile`, `offline_access`, `User.Read`
  - to read: `Mail.Read`, `Calendars.Read`, `Files.Read.All`, `Sites.Read.All`
- **Grant admin consent**

## 2. Connector in Weldall (administrator)

1. In the configuration repository, copy the template and enter the directory (tenant) ID and the application (client) ID, in lowercase. `requiredScopes` stays empty to offer the connector to everyone who can sign in, or names a scope to limit it.

   ```sh
   cp STACK/templates/weldall-config/microsoft-365.yml weldall/
   ```

2. Plan, approval and apply as in [Apply](weldall-config.md#3-apply). The connector is created switched off.
3. **Person:** under **Administration > Connectors**, open **Microsoft 365** and enter the client secret.
4. Set `enabled: true`, then plan, apply and commit again. If the plan says `blocked`, the secret is missing.

Was the connector created by hand before? Then import it instead of copying the template: `./iac.sh import connector microsoft-365 --as connector.microsoft_365`, with the connector's own key. Its secret and people's connections stay.

The permissions in Entra and in the connector must match exactly. Microsoft issues every permission consented for the app, and Weldall rejects a connection with more or fewer (`grant_mismatch`).

## 3. Connect and check (each person)

Install the CLI in the version of your [stack manifest](../manifest/README.md) (`cli`):

```sh
npm install --global @weldall/cli@X.Y.Z
weldall config set-issuer https://weldall.example.com
weldall login
weldall connections connect microsoft-365 --name my-microsoft
weldall request --connection my-microsoft \
  'https://graph.microsoft.com/v1.0/me/messages?$top=5&$select=subject,from'
```

The last command lists five mails. `weldall login` needs the scope `weldall:login`.

## Add writing later

Follow [Writing](https://docs.weldall.ai/connectors/#writing), including its caution about confirming every change. Then change the permissions in Entra and in the connector together and let people run `weldall connections reconnect my-microsoft`.
