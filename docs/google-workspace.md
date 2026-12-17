# Connect Google Workspace

After this, people read their Gmail, calendar and Drive through Weldall, each with their own account and rights. Weldall keeps the Google credentials; neither the client nor the agent sees them. This works the same on every installation, one server or Google Cloud. Reference: [Connectors](https://docs.weldall.ai/connectors/#set-up-google).

Start read-only. Writing can follow later; people then reconnect once.

A coding agent can guide through steps 1 and 2 and run step 3 with the person, who signs in. The person types the client secret directly into Weldall. Agents never ask for it in the chat.

## 1. OAuth client (Workspace administrator)

In the [Google Cloud Console](https://console.cloud.google.com/):

1. Create a project **inside your organization**, not under "No organization".
2. **APIs & Services > Library**: enable the **Gmail API**, the **Google Calendar API** and the **Google Drive API**.
3. **Google Auth platform > Branding**: set up the consent screen with the audience **Internal**. Only accounts of your organization can then use the app, and Google does not have to verify it.
4. **Google Auth platform > Clients > Create client**: type **Web application**, authorized redirect URI `https://weldall.example.com/api/connectors/google/callback`. Google shows the client secret only once. A new redirect URI can take from minutes to a few hours to work.

## 2. Connector in Weldall (administrator)

Under **Administration > Connectors > Add connector > Google Workspace**:

- connector key `google`, and the client ID and client secret from step 1
- **Allowed permissions**: **Read your mail**, **View calendars** and **View your Drive files**
- **Required Weldall scopes**: empty to offer it to everyone who can sign in, or a scope to limit it

Then enable the connector. To keep it in the [configuration repository](weldall-config.md), run `./iac.sh import connector google --as connector.google` there; the secret stays in Weldall.

## 3. Connect and check (each person)

Install the CLI in the version of your [stack manifest](../manifest/README.md) (`cli`):

```sh
npm install --global @weldall/cli@X.Y.Z
weldall config set-issuer https://weldall.example.com
weldall login
weldall connections connect google --name my-google
weldall request --connection my-google \
  'https://www.googleapis.com/calendar/v3/calendars/primary/events?maxResults=5'
```

On Google's consent page, tick **every** permission; Weldall rejects a connection with fewer (`grant_mismatch`). The last command returns up to five calendar events. `weldall login` needs the scope `weldall:login`.

## If it does not work

- `redirect_uri_mismatch`: the redirect URI in step 1 must match exactly.
- Google blocks the app: in the Google Admin console, under **Security > Access and data control > API controls**, a Workspace administrator turns on **Trust internal apps**.
- An API answers that it is disabled: enable it in the project from step 1.

## Sign in to Weldall with Google

Only if people should also log in with Google: create the project and the consent screen as in step 1, if they do not exist yet. Then create a separate client of the type **Web application**, with the redirect URI `https://weldall.example.com/api/auth/callback/00000000-0000-4000-8000-000000000001`. In the [installer](https://docs.weldall.ai/installer/), enter the issuer `https://accounts.google.com` and your domain under **Allowed email domains**.

## Add more later

Docs and Sheets, sending mail, changing events, Chat and BigQuery are further permissions of the same connector, see [Connectors](https://docs.weldall.ai/connectors/#set-up-google). Enable the matching API, add the permission in the connector and let people run `weldall connections reconnect my-google`. Weldall offers Docs and Sheets only with editing; for reading, **View your Drive files** is enough. Before you allow sending or changing, set the client policy to confirm every change, see [Client policy](https://docs.weldall.ai/infrastructure-as-code/#client-policy).
