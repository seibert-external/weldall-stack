# Protokoll Phase 1: Referenzlauf in `weldall-reference`

Datum: 2026-11-23 (Zeiten MEZ, Log-Zeitstempel UTC). Projekt `weldall-reference` (Nummer 131403813695), Region `europe-west3`.
Ausgeführt lokal auf macOS mit gcloud 594.0.1 (beta 2026.11.21), Konto `ADMIN_ACCOUNT` (Projektrolle nur `roles/owner`), `node` 24, `jq`, `envsubst` (Homebrew). Skripte aus `phase1/`, `env.sh` mit `PROJECT=weldall-reference`, `WELDALL_VERSION=0.9.0` (Tag auf Docker Hub vorhanden, amd64).

**Ergebnis:** Weldall läuft auf Cloud Run unter <https://weldall-131403813695.europe-west3.run.app>, verbunden mit Cloud SQL über den Proxy-Sidecar mit IAM-Anmeldung, ohne Datenbankpasswort. Alle acht Skripte liefen auf Anhieb mit Exit 0. **An Skripten und Template wurde nichts geändert.** ABLAUF.md wurde um drei Beobachtungen ergänzt (siehe unten).

Legende: **beobachtet** = Ausgabe oder Log im Lauf gesehen; **vermutet** = Schluss daraus, nicht direkt gesehen.

## Schritte

| Schritt | Aufruf | Start–Ende | Dauer | Ergebnis |
|---|---|---|---|---|
| 1 | `./01-apis.sh` | 17:53:16–17:53:28 | 12 s | 4 APIs aktiv |
| 2 | `./02-instance.sh` (im Hintergrund) | 17:53:34–18:07:30 | 13 min 56 s | Instanz `RUNNABLE`, Datenbank `weldall` |
| 3 | `./03-service-accounts.sh` (parallel zu 2) | 17:53:41–17:53:53 | 12 s | 2 SAs, 2 Rollen |
| 6 | `./06-secrets.sh` (parallel zu 2, vorgezogen) | 17:53:57–17:54:37 | 40 s | 7 Secrets, Leserecht `weldall-run` |
| 4 | `./04-iam-db-user.sh` | 18:07:46–18:07:54 | 8 s | IAM-Nutzer angelegt |
| 5 | `./05-grant.sh` | 18:08:07–18:08:18 | 11 s | Grant ok, aufgeräumt |
| 7 | `./07-deploy.sh` | 18:08:47–18:09:45 | 58 s | Revision `weldall-00001-9nw` bereit |
| 8 | `./08-verify.sh` | 18:10 | < 10 s | "Verification passed" |
| – | neue Revision erzwungen | 18:12:19–18:12:38 | 19 s | `weldall-00002-vbs`, 08 bestanden |
| – | Kaltstart nach Leerlauf | Anfrage 18:34:43 | 7,4 s Antwortzeit | 200, 08 bestanden |

Schritt 6 lief vor 4 und 5, weil er von der Instanz unabhängig ist. Die Bedingung "Grant vor erstem Start" blieb gewahrt: 05 endete 18:08:18, 07 begann 18:08:47.

### 1. APIs (`01-apis.sh`)

Beobachtet: `Operation ... finished successfully`, danach gelistet `iam`, `run`, `secretmanager`, `sqladmin`. Keine Stolpersteine.

### 2. Instanz (`02-instance.sh`)

Beobachtet: `Created [.../instances/weldall-db]`, `Created database [weldall]`. Nachkontrolle mit `gcloud sql instances describe weldall-db`:

- `state: RUNNABLE`, `POSTGRES_16`, `ENTERPRISE`, `db-f1-micro`, Zone `europe-west3-a`
- `ipAddresses`: `PRIMARY 34.179.180.132`, `OUTGOING 34.185.229.252`, keine private IP
- `databaseFlags`: `cloudsql.iam_authentication: on`
- `authorizedNetworks`: leer
- `sslMode: ALLOW_UNENCRYPTED_AND_ENCRYPTED` (Standard; der Proxy verschlüsselt ohnehin)
- Datenbanken `postgres`, `weldall`; Nutzer nur `postgres` (BUILT_IN)

Keine Organisationsrichtlinie gegen öffentliche IP oder Region (beobachtet: keine Fehlermeldung).

### 3. Service Accounts (`03-service-accounts.sh`)

Beobachtet: `weldall-run` und `weldall-proxy-run` angelegt; `weldall-run` hat genau `roles/cloudsql.client` und `roles/cloudsql.instanceUser`; `weldall-proxy-run` hat keine Projektrolle. Keine IAM-Verzögerung bemerkbar (der Proxy verband sich beim ersten Start 15 min später ohne 403).

### 6. Secrets (`06-secrets.sh`)

Beobachtet: sieben Secrets mit Version 1, Replikation `userManaged` in `europe-west3`, Binding `roles/secretmanager.secretAccessor` nur für `weldall-run` (stichprobenartig an `weldall-connector-kek` geprüft). Keine Werte in der Ausgabe. Die Generierung entspricht Zeichen für Zeichen dem Snippet in `apps/docs/src/content/docs/google-cloud.mdx`. Kein Secret `weldall-postgres-url`.

### 4. IAM-Datenbanknutzer (`04-iam-db-user.sh`)

Beobachtet: `weldall-run@weldall-reference.iam` mit Typ `CLOUD_IAM_SERVICE_ACCOUNT`.

### 5. Grant (`05-grant.sh`)

Vorher geprüft (beobachtet): eigenes Konto hat im Projekt nur `roles/owner`; `dataApiAccess` leer (= aus), `settingsVersion 1`.

Ausgabe mit Zeitstempeln (gekürzt):

```
18:08:07 ==> Allow the Data API on weldall-db (temporarily)
18:08:08 Patching Cloud SQL instance...
18:08:09 .done.
18:08:09 ==> Add ADMIN_ACCOUNT as temporary IAM database user with cloudsqlsuperuser
18:08:11 Created user [ADMIN_ACCOUNT].
18:08:11 ==> Grant weldall-run@weldall-reference.iam what prisma migrate deploy needs
18:08:13 - message: Execution complete. 1 result set(s) returned.
18:08:13 results:
18:08:13 - {}
18:08:13 ==> Check the grant
18:08:14   rows:
18:08:14   - values:
18:08:14     - value: 'true'              # db_create
18:08:14     - value: 'true'              # schema_create
18:08:14     - value: cloudsqlsuperuser   # db_owner
18:08:14     - value: pg_database_owner   # public_owner
18:08:14 ==> Remove temporary database user ADMIN_ACCOUNT
18:08:16 .done.
18:08:16 ==> Disallow the Data API again
18:08:18 .done.
```

Dauer der Patches (beobachtet, aus `gcloud sql operations list`): `UPDATE` ALLOW 17:08:08.533–17:08:09.141 UTC (0,6 s), `UPDATE` DISALLOW 17:08:17.903–17:08:18.639 UTC (0,7 s). Kein `WARNING` beim Aufräumen, kein Retry nötig (die erste `execute-sql` lief 2 s nach dem Anlegen des Nutzers).

Nachkontrolle (beobachtet): `gcloud sql users list` zeigt nur `postgres` und `weldall-run@weldall-reference.iam`; `settings.dataApiAccess = DISALLOW_DATA_API`; Instanz `RUNNABLE`.

Audit-Log (beobachtet): `gcloud logging read 'protoPayload.methodName:"ExecuteSql"'` liefert nichts. Im Admin-Activity-Log stehen nur `cloudsql.instances.create` und viermal `cloudsql.instances.update` (je Patch zwei Einträge) mit `principalEmail ADMIN_ACCOUNT`. Weder `ExecuteSql` noch `users.insert/delete` erscheinen. Vermutet: Diese laufen als Data-Access- bzw. nicht protokollierte Aufrufe; ohne eingeschaltete Data-Access-Audit-Logs für Cloud SQL gibt es keinen Nachweis, wer den Grant ausgeführt hat. In ABLAUF.md nachgetragen.

Hinweis zu `execute-sql` (beobachtet): Zwei Anweisungen in einem `--sql` ergeben "1 result set(s) returned" mit leerem Ergebnis. Dass beide Grants wirkten, zeigt erst die Prüfabfrage. Ob `execute-sql` bei einem SQL-Fehler einen Exit-Code ungleich 0 liefert, wurde nicht geprüft (kein Fehlerfall aufgetreten); die Retry-Schleife in `05-grant.sh` verlässt sich darauf.

### 7. Deploy (`07-deploy.sh`)

Beobachtet: `service.yaml` gerendert ohne offene Platzhalter, `Creating Revision ... done`, `Routing traffic ... done`, URL `https://weldall-131403813695.europe-west3.run.app`, `allUsers` als `roles/run.invoker` gesetzt (keine Organisationsrichtlinie dagegen). Die Abschlusstabelle zeigt in `status.url` die Hash-URL `https://weldall-dqy3wdygeq-ey.a.run.app`; das ist erwartet (beide URLs zeigen auf denselben Service), der Issuer ist die deterministische URL. In ABLAUF.md nachgetragen.

### 8. Prüfung (`08-verify.sh`)

Beobachtet (erste Revision):

- Issuer `https://weldall-131403813695.europe-west3.run.app` = Service-URL
- `/api/me/skills`: `{"error":"invalid_token","error_description":"DPoP authorization required"}`
- Log: Proxy `ready for new connections` 17:09:26.626, `23 migrations found` 17:09:31.202, alle 23 `Applying migration` 17:09:31.48–17:09:32.95, `All migrations have been successfully applied.` 17:09:32.945, `Deployment initialization completed` 17:09:33.707, `Weldall server initialized` 17:09:35.675
- keine Log-Einträge `severity>=ERROR`; die einzigen `WARNING` sind die erwarteten 401 auf `/api/me/skills`
- `POSTGRES_URL=postgresql://weldall-run%40weldall-reference.iam@127.0.0.1:5432/weldall?sslmode=disable`
- "Verification passed"

Schwäche von `08-verify.sh` (beobachtet, nicht geändert): Die Weldall-Zeilen tragen im Log keinen Schweregrad (`severity` leer = DEFAULT). Die Prüfung `severity>=ERROR` fängt deshalb nur Proxy- und Plattformfehler, keine Weldall-Fehler. Fehler von Weldall würden nur in der grep-Zeile (`rror|denied|FATAL|password`) sichtbar, ohne dass das Skript scheitert. Für diesen Lauf habe ich zusätzlich über den ganzen Service nach `error`, `denied`, `password`, `P1001`, `P3018` gesucht: einziger Treffer `proxy server error: accept tcp4 127.0.0.1:5432: use of closed network connection` beim Herunterfahren der Revision 1 um 17:12:40 (nach `SIGTERM`, normal).

## Startreihenfolge und Kaltstart

| Start | Grund laut Log | Proxy "ready for new connections" | Proxy-Startup-Probe ok | "migrations found" | Migrationen | "server initialized" |
|---|---|---|---|---|---|---|
| Revision 1 | `DEPLOYMENT_ROLLOUT` | 17:09:26.626 | 17:09:27.370 (2. Versuch) | 17:09:31.202 | 23 angewendet | 17:09:35.675 |
| Revision 2 (erzwungen) | `DEPLOYMENT_ROLLOUT` | 17:12:25.120 | 17:12:25.867 (2. Versuch) | 17:12:29.132 | `No pending migrations to apply.` | 17:12:31.547 |
| Kaltstart Rev. 2 | `AUTOSCALING` | 17:35:01.909 | 17:35:02.835 (2. Versuch) | 17:35:04.756 | `No pending migrations to apply.` | 17:35:06.651 |

Revision 2 erzwungen mit einer Kopie von `service.yaml` plus Label `phase1-restart: "r2"` unter `spec.template.metadata.labels` (Kopie im Scratchpad, `service.yaml` und Template unverändert), `gcloud run services replace <kopie> --region europe-west3`. Hinweis: Ein erneutes `07-deploy.sh` erzeugt deshalb eine Revision 3 ohne dieses Label.

Kaltstart: letzte Anfrage gegen 17:12:43 UTC; beobachtet `SIGTERM signal received` des Proxys um 17:27:47 UTC (Instanz nach etwa 15 min Leerlauf beendet). Anfrage um 17:34:43 UTC: `200` nach 7,41 s; Log zeigt `Starting new instance. Reason: AUTOSCALING` um 17:35:01.559. (Die Differenz zwischen Anfragezeit und Log-Zeit liegt an der lokalen Uhrzeitmessung vor dem `curl`, das zuvor noch ein Log-Lesen ausführte.) Danach `08-verify.sh` erneut: "Verification passed".

## Antworten auf die offenen Fragen

**Wem gehört die Datenbank `weldall`, und reichen die zwei Grants?**
Beobachtet: `db_owner = cloudsqlsuperuser`, `public_owner = pg_database_owner` (wie in BEFUND erwartet). Nach den zwei Grants (`CREATE ON DATABASE`, `ALL ON SCHEMA public`) liefen alle 23 Migrationen ohne `permission denied`, Deployment-Init und Serverstart ebenfalls. Die Grants reichen für Migration und Betrieb. Die Gegenprobe ohne `CREATE ON DATABASE` wurde in Google Cloud nicht wiederholt (nur lokal in BEFUND).

**Reicht die Owner-Rolle für `execute-sql`?**
Beobachtet: Ja. Das Konto hatte im Projekt nur `roles/owner`, keine zusätzliche Rolle wurde vergeben, `execute-sql` lief beim ersten Versuch ohne Retry. Keine Organisationsrichtlinie gegen Data API oder `--database-roles`.

**Startet das Umschalten der Data API die Instanz neu?**
Beobachtet: Nein. Beide `patch --data-api-access` dauerten unter einer Sekunde, die Instanz blieb `RUNNABLE`, in `gcloud sql operations list` erscheint nur je ein `UPDATE` ohne `RESTART`.

**Greift die Startreihenfolge, auch beim Kaltstart?**
Beobachtet: Ja, bei allen drei Starts (Tabelle oben) steht "ready for new connections" vor der bestandenen Proxy-Startup-Probe und diese vor "migrations found"; der Abstand liegt bei 2 bis 5 s. Kein `P1001`, kein `Can't reach database server`.
Vermutet: Dass die Reihenfolge von `container-dependencies` erzwungen und nicht nur zufällig ist (der Proxy ist mit etwa 0,3 s ohnehin viel schneller als der Weldall-Container). Ein Test mit absichtlich verzögertem Proxy wurde nicht gemacht.

**Erreicht die Startup-Probe den Proxy mit `--http-address=0.0.0.0`?**
Beobachtet: Ja. Proxy-Log `Starting health check server at 0.0.0.0:9090`, Plattform-Log `STARTUP HTTP probe succeeded after 2 attempts for container "cloud-sql-proxy" on port 9090 path "/startup"` und `LIVENESS HTTP probe succeeded ... path "/liveness"`, bei jedem Start. Ob es auch mit dem Standard `localhost` ginge, wurde nicht getestet.

**Netzweg** (Frage 4 aus ABLAUF): Beobachtet: `authorizedNetworks` leer, keine private IP, der Proxy verbindet trotzdem (`Accepted connection` bei jedem Start).

## Beleg: kein Datenbankpasswort (alles beobachtet, Stand nach dem Kaltstart)

- `POSTGRES_URL` der laufenden Revision `weldall-00002-vbs` ist eine normale Variable: `postgresql://weldall-run%40weldall-reference.iam@127.0.0.1:5432/weldall?sslmode=disable`, ohne `:<passwort>@`. Alle anderen Variablen sind entweder `WELDALL_ISSUER` oder Verweise auf die sieben Secrets.
- `gcloud secrets describe weldall-postgres-url`: `NOT_FOUND`. Die Secret-Liste enthält nur die sieben Weldall-Secrets.
- `gcloud sql users list`: `weldall-run@weldall-reference.iam` Typ `CLOUD_IAM_SERVICE_ACCOUNT`, sonst nur `postgres` (BUILT_IN).
- Temporärer Nutzer `ADMIN_ACCOUNT` ist entfernt (Operation `DELETE_USER` DONE, nicht mehr in der Liste).
- `settings.dataApiAccess = DISALLOW_DATA_API`.
- Für `postgres` wurde nie ein Passwort gesetzt (kein `--root-password`, kein `set-password` im Operations-Log). Vermutet: `postgres` ist damit ohne Passwort nicht anmeldbar; nicht geprüft.
- Die Anmeldung als `weldall-run` selbst ist im Cloud-SQL-Log nicht sichtbar (Verbindungsprotokollierung `log_connections` ist aus). Dass die Anmeldung per IAM-Token lief, schließe ich (vermutet, aber zwingend) daraus, dass die URL kein Passwort enthält, Migrationen als `weldall-run` erfolgreich waren und der Proxy mit `--auto-iam-authn` läuft.

## Änderungen

- Skripte, `service.yaml.tmpl`, `env.sh`: **keine**.
- `ABLAUF.md`: (1) Referenzlauf lokal mit gcloud 594 ohne Skriptänderung, (2) `status.url` zeigt Hash-URL, (3) Audit-Log enthält `ExecuteSql` nicht ohne Data-Access-Logs.
- Generiert durch 07: `service.yaml` (nur Secret-Namen, keine Werte).

## Was nicht geprüft wurde

- Installer/Setup in der Oberfläche (in dieser Phase optional).
- Verhalten von `execute-sql` bei SQL-Fehlern (Exit-Code).
- Gegenprobe ohne `CREATE ON DATABASE` in Cloud SQL.
- Startreihenfolge bei langsamem Proxy (ob `container-dependencies` wirklich wartet).
- Health-Server des Proxys auf `localhost` statt `0.0.0.0`.
- Ob `postgres` ohne Passwort wirklich gesperrt ist.

## Offen / Entscheidung nötig

- Audit-Nachweis des Grants: Data-Access-Audit-Logs für Cloud SQL einschalten (vor dem Grant), wenn PAYBACK nachvollziehen will, wer `ExecuteSql` ausgeführt hat. Im Referenzprojekt nicht geschehen.
- `08-verify.sh`: Weldall-Fehler ohne Schweregrad lassen die Prüfung nicht scheitern. Ob das Skript zusätzlich nach `P1001`/`P3018`/`permission denied` suchen und dann scheitern soll, ist eine kleine Änderung, die ich nicht vorgenommen habe.
- Laufende Kosten: Cloud SQL `db-f1-micro` läuft weiter (Umgebung bleibt für die nächsten Phasen stehen).
