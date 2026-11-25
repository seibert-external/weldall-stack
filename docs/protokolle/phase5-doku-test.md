# Phase 5: Test der Anleitung "How to: Deploy Weldall on Google Cloud" (nur gcloud)

Datum: 2026-11-25, 15:09 bis 15:55 MEZ (Zeiten in MEZ; Log-Zeitstempel in UTC = MEZ − 1 h).
Projekt `weldall-ref-test` (frisch, leer), Region `europe-west3`. Ausführendes Konto: `ADMIN_ACCOUNT` (Owner im Projekt).
Getestet: `apps/docs/src/content/docs/google-cloud.mdx` im Worktree `weldall-inv-132-docs` (Branch `docs/inv-132-run-at-customer`, uncommittet), Stand vor diesem Test.

Versionen: gcloud 594.0.1 lokal (beta 2026.11.21), Weldall **0.8.0** (22 Migrationen) → **0.9.0** (23, neu `0022_client_policy`) → **0.8.0**, Cloud SQL Auth Proxy 2.28.0, Discovery Proxy 0.1.1, `db-f1-micro`, PostgreSQL 16 Enterprise.

## Ergebnis

- Die Anleitung führt von null zu einem laufenden, passwortlosen Weldall (beobachtet: `POSTGRES_URL` ohne Passwort, Datenbanknutzer nur `postgres` und `weldall-run@weldall-ref-test.iam`, kein Datenbankpasswort an irgendeiner Stelle gesetzt oder gelesen).
- Upgrade 0.8.0 → 0.9.0 und Rollback nach Anleitung funktionieren, belegt per SELECT (23 → 22 Migrationen).
- Drei Korrekturen an der Anleitung waren nötig (EN und DE gleich), Einzelheiten unten: Fehlerfall "Start vor dem Grant" war falsch beschrieben und ohne Befehle; die Log-Abfrage in Schritt 7 zeigte nach Upgrade/Neustart nicht die neue Revision; der lesende Schema-Nachweis beim Rollback hatte keine Befehle.
- Cloud Shell: gcloud 592.0.0 mit Beta-Komponente, `--database-roles` und `--data-api-access` vorhanden (beobachtet über `gcloud cloud-shell ssh`). Die Schritte selbst liefen lokal, nicht in der Cloud Shell.
- Installer im Browser nicht durchlaufen (Vorgabe), eigene Domain nicht Teil des Tests.
- Am Ende alles gelöscht, Listen leer (siehe Aufräumen).

## Abweichungen von der Anleitung, die nicht an der Anleitung liegen

- `gcloud config set project` nicht ausgeführt (Vorgabe: globale Konfiguration nicht ändern). Stattdessen `export CLOUDSDK_CORE_PROJECT=weldall-ref-test` in jeder Shell. Die Variablen standen in einer Datei im Scratchpad, die jeder Aufruf geladen hat; `WELDALL_URL` (eigentlich aus Schritt 6) stand mit darin.
- Befehle wurden per `sed` aus der MDX-Datei gezogen und ausgeführt, nicht abgetippt.
- Schritte 3 und 5 liefen, während die Instanz aus Schritt 2 noch entstand (unabhängig voneinander, ändert nichts am Ergebnis).
- Bestätigungsabfragen (`gcloud sql databases delete`, `gcloud sql backups restore`) liefen ohne TTY ohne Rückfrage durch; in einem Terminal fragt gcloud `Do you want to continue (Y/n)?`.
- Für den Proxy gibt es auf Docker Hub nur `0.1.1`. Das "Upgrade" in Schritt 11 war deshalb eine neue Revision mit derselben Version; geprüft ist der Ablauf (neue Revision, Rückweg, Pin, `--to-latest`), nicht ein echter Versionswechsel.

## Schritte

| Zeit (MEZ) | Schritt | Dauer | Ergebnis |
|---|---|---|---|
| 15:10:11–15:10:20 | 1. Dienste aktivieren | 9 s | ok |
| 15:10:26–15:20:09 | 2. Instanz anlegen | 9 min 43 s | `RUNNABLE`, automatische Backups aus (`backupConfiguration.enabled=False`, wie die Anleitung sagt), Flag `cloudsql.iam_authentication=on`, Edition ENTERPRISE |
| 15:20:09–15:20:17 | 2. Datenbank `weldall` | 8 s | ok |
| 15:10:31–15:10:38 | 3. Dienstkonten und Rollen | 7 s | ok |
| 15:12:19–15:12:45 | 5. Secrets | 26 s | 7 Secrets, je Version 1, Accessor für `weldall-run`; Temp-Datei danach weg; kein Wert ausgegeben |
| 15:20:22–15:20:27 | 4. IAM-Datenbanknutzer | 5 s | ok |
| 15:20:41–15:25:41 | 4. Grant **absichtlich übersprungen**, Fehlerfall und Rückweg | – | siehe Kernpunkt 1 |
| 15:25:41 | 7. Prüfen | – | Issuer = `$WELDALL_URL`, `/api/me/skills` → `invalid_token` (`DPoP authorization required`), alle 22 Migrationen, `Deployment initialization completed`, `Weldall server initialized`, `POSTGRES_URL` ohne Passwort |
| 15:26:28–15:26:38 | 8. Discovery Proxy | 10 s | beide Dokumente `identical` (Inhalt geprüft: Issuer, 1 Schlüssel), `404`, `405` |
| 15:27:18–15:28:34 | 9. Backup | 1 min 16 s | ID `1795616839158`, `SUCCESSFUL` |
| 15:28:41–15:29:13 | 9. Upgrade auf 0.9.0 | 32 s | genau `0022_client_policy` angewendet; kein Ausfall |
| 15:31:09–15:48:29 | 10. Rollback | 17 min 20 s | siehe Kernpunkt 2 |
| 15:51:02–15:51:50 | 11. Proxy aktualisieren/zurückrollen | ca. 1 min | wie beschrieben |
| 15:52:09–15:54:20 | Abbau | 2 min 11 s | alles gelöscht |
| 15:55 | `pnpm format:check`, Docs-Build | – | bestanden, 0 Fehler, 0 Warnungen (außer Sitemap-Hinweis), `dist` entfernt |

## Kernpunkt 1: Start vor dem Grant

### Fall A: gar kein Grant (das, was einem Leser passiert, der den Hinweis überliest)

Beobachtet:

- `gcloud run services replace service.yaml` scheiterte nach 22 s: `The user-provided container failed the configured startup probe checks.` Revision `weldall-00001-drd`, Service `Ready=False`.
- Log: Proxy `ready for new connections`, `22 migrations found`, dann `Error: ERROR: permission denied for schema public` aus `sql_migration_persistence::initialize` (Prisma legt `_prisma_migrations` an und darf das nicht), `Container called exit(1)`. **Kein `P3018`, kein `permission denied for database weldall`.** Die Anleitung beschrieb einen anderen Fall.
- Datenbank danach leer: `SELECT count(*) FROM pg_tables WHERE schemaname='public'` → `0`.
- `add-iam-policy-binding` für `allUsers` funktioniert auch auf dem nicht bereiten Service; die URL antwortet ohne bereite Revision.
- Erneutes `gcloud run services replace` mit unveränderter `service.yaml`: **keine neue Revision**, gcloud meldet nach 2 s wieder den Fehler von `weldall-00001-drd`. Ein Leser käme so nicht weiter.

### Fall B: nur `GRANT ALL ON SCHEMA public` (halber Grant; der Fall, den die Anleitung beschrieb)

Hergestellt mit den Befehlen aus Schritt 4, nur mit dem Schema-Grant. Dann Neustart per Label (`gcloud run services update … --update-labels restart=…`).

Beobachtet:

- Revision `weldall-00002-mc7`: `Applying migration 0001_baseline`, `Error: P3018`, `ERROR: permission denied for database weldall`.
- Nächster Start, Revision `weldall-00003-6x8`: `Error: P3009`, `The 0001_baseline migration started at … failed`.

Damit stimmt die bisherige Beschreibung der Anleitung, aber nur für den halben Grant (das stand so auch in `phase1-manuell/BEFUND.md`).

### Rückweg nach Anleitung

Hinweis vorher: "delete the database `weldall`, create it again, run the grant again and deploy a new revision" (ohne Befehle).

Beobachtet:

- `gcloud sql databases delete weldall --instance weldall-db`: 1 s, ohne Fehler (keine offenen Verbindungen, die Container hatten sich beendet).
- `gcloud sql databases create weldall --instance weldall-db` und der Grant-Block aus Schritt 4 unverändert: 12 s, `true true`, temporärer Nutzer entfernt, Data API gesperrt.
- "Deploy a new revision": `gcloud run services replace service.yaml` legte hier eine neue Revision an (`weldall-00004-nlv`), aber nur, weil das Label aus Fall B die Spezifikation verändert hatte. Ohne das (Fall A) hätte es nichts getan. Alle 22 Migrationen liefen durch.
- Die Log-Abfrage aus Schritt 7 zeigte danach alle Fehler der früheren Revisionen mit, ohne Revisionsbezug.

Ergebnis: Der Rückweg funktioniert inhaltlich, aber die Anleitung nannte den falschen Fehler für den häufigen Fall, keinen Befehl, und der naheliegende Befehl für "neue Revision" tut nichts.

Korrektur (EN/DE): Hinweis "Grant before the first start" neu: Fall A (`permission denied for schema public`, nichts angelegt) → Grant ausführen, neue Revision per Label-Befehl, mit Hinweis, dass `replace` mit unveränderter Datei keine anlegt; Fall B (`P3018`/`P3009`) → Datenbank löschen und neu anlegen (Befehle angegeben), Grant, neue Revision. "Solange die Datenbank leer ist" ersetzt durch "solange der Installer nicht gelaufen ist", weil die Datenbank nach `P3018` nicht leer ist (`_prisma_migrations`). Schritt 7 verweist bei Fehlern auf den Hinweis.

Nicht geprüft: Fall A gefolgt von Grant und Label-Neustart ohne Datenbank löschen (vermutet: funktioniert, weil die Datenbank leer bleibt und `docker.mdx` genau das beschreibt; beobachtet ist nur, dass die Datenbank nach Fall A leer war).

## Kernpunkt 2: Upgrade und Rollback mit `gcloud run services replace` auf zwei Containern

### Upgrade

- `WELDALL_VERSION=0.9.0`, `service.yaml` mit dem Block aus Schritt 6 neu geschrieben, `replace`: 32 s, Revision `weldall-00005-h6l`.
- Log der neuen Revision: `23 migrations found`, nur `Applying migration 0022_client_policy`, `All migrations have been successfully applied.`, Init, Serverstart (14:29:02–14:29:05 UTC).
- Verfügbarkeit (Statuscodes alle 5 s von `/.well-known/openid-configuration` und `/setup`, 15:26:59–15:31:05, 47 Messungen): durchgehend `200`. Kein Ausfall.
- SELECT (Data API, temporärer Nutzer nur `pg_read_all_data`): 23 Migrationen, letzte `0022_client_policy`, keine fehlgeschlagenen; Spalte `policy` in `CliSettings`, `GroupScopeAssignment` (neu) und `OauthClient` (älter).

**Befund:** Die Anleitung sagt nach dem Upgrade "Run the checks from step 7 again". Deren Log-Abfrage (`--order=asc --limit 200`, ohne Revision) lieferte die 200 **ältesten** Einträge des Dienstes, letzter Zeitstempel 14:27:40 UTC, also vor dem Upgrade. `0022` tauchte darin nicht auf (beobachtet, `grep -c 0022` → 0). Ein Leser sieht nach dem Upgrade wieder den ersten Start und hält ihn für den neuen.
Korrektur (EN/DE): Schritt 7 liest jetzt nur die neueste Revision (`REVISION=$(… --format="value(status.latestCreatedRevisionName)")`, Filter auf `revision_name`), mit einem Satz dazu. `latestCreated` statt `latestReady`, damit die Abfrage auch eine gescheiterte Revision zeigt. Danach geprüft: zeigt nach dem Rollback genau den Start von `weldall-00007-cdt`.

### Rollback (Reihenfolge der Anleitung)

1. **Altes Image zuerst** (15:31:09–15:31:29, 20 s): `WELDALL_VERSION=0.8.0`, `service.yaml` neu, `replace` → `weldall-00006-b54`, `22 migrations found`, `No pending migrations to apply.`. Die 0.9.0-Revision bekam `SIGTERM` um 14:31:31 UTC und startete danach nicht mehr (Log von `weldall-00005-h6l` geprüft, keine Einträge danach).
2. **Restore** (15:32:07–15:47:46, **15 min 39 s**): `gcloud sql backups restore 1795616839158 --restore-instance weldall-db --backup-instance weldall-db`, `rc=0`. `/setup` antwortete `500` von 15:32:53 bis 15:46:17 (**ca. 13,4 min**), ab 15:42:57 abwechselnd 200 und 500 (PostgreSQL-Start laut `pg_postmaster_start_time()` 14:44:57 UTC). `/.well-known/openid-configuration` durchgehend `200`. Die Revision `weldall-00006-b54` hat 10× `P1001` und 10× `failed to connect` im Log.
3. **Neustart** per Label (15:48:09–15:48:29, 20 s) → `weldall-00007-cdt`, `22 migrations found`, `No pending migrations to apply.`, `Weldall server initialized`, keine Fehler. Danach durchgehend `200`.
4. **Prüfen**: Block aus Schritt 10 wie geschrieben ok; danach die korrigierte Schritt-7-Abfrage ebenfalls ok (Issuer, `invalid_token`, Log der neuen Revision, `POSTGRES_URL`).

**Nachweis Schema** (SELECT, 15:49:23–15:49:39): 22 Migrationen, letzte `0021_iac_secret_primitives`, keine fehlgeschlagenen; `policy` nur noch in `OauthClient` (die beiden Spalten aus `0022` sind weg); `weldall-run` hat weiter `CREATE` auf Datenbank und Schema und besitzt `_prisma_migrations`. Danach Nutzerliste nur `postgres` und `weldall-run@weldall-ref-test.iam`, `DISALLOW_DATA_API` (geprüft). Benutzt wurde das Lese-Skript aus Teil B (Projekt angepasst, Abfrage nach Markierungs-Scopes entfernt, sonst nur SELECT; vor Nutzung geprüft) sowie danach der neue Dokublock (unten) wörtlich: `22`, `0021_iac_secret_primitives`, aufgeräumt.

Gesamt: Rollback 17 min 20 s vom ersten Befehl bis zum Neustart, Ausfall der datenbankabhängigen Seiten ca. 13,4 min, nur während des Restores. Die Zahlen in der Anleitung (16 min, ca. 13,5 min) passen; nicht geändert.

**Befund:** Die Anleitung sagte für den Schema-Nachweis nur "use the Data API as in step 4 with `pg_read_all_data`", ohne Befehle.
Korrektur (EN/DE): fertiger Block (Data API erlauben, temporärer Nutzer mit `pg_read_all_data`, ein SELECT auf `_prisma_migrations`, Nutzer löschen, Data API sperren) mit Erwartung (`migrations` = Zahl aus `N migrations found` der älteren Version) und dem Hinweis, die letzten zwei Befehle auch bei Fehlern auszuführen. Der doppelte Log-Block in Schritt 10.4 entfällt, weil Schritt 7 jetzt revisionsbezogen ist.

Ergebnis: `gcloud run services replace` auf dem Service mit zwei Containern wechselt das Image sauber, in beide Richtungen; der Auth Proxy bleibt unverändert, `container-dependencies` greift (Proxy vor Weldall bereit, in jeder Revision beobachtet).

## Kernpunkt 3: Cloud Shell

`gcloud cloud-shell ssh --authorize-session --command …` lief ohne interaktiven Schritt (Cloud Shell wurde gestartet; lokal wurde `~/.ssh/known_hosts` von gcloud ergänzt, sonst keine Änderung an SSH-Schlüsseln).

Beobachtet in der Cloud Shell:

- Google Cloud SDK **592.0.0**, `beta 2026.10.30`, `alpha`, `preview`.
- `gcloud beta sql instances execute-sql --help` vorhanden; `gcloud sql users create --help` kennt `--database-roles`; `gcloud beta sql instances patch --help` kennt `--data-api-access`.
- `jq-1.7` vorhanden. `node` fehlt in der nicht-interaktiven SSH-Shell, ist in einer interaktiven Bash aber da (`/usr/local/nvm/versions/node/v26.13.0`, über nvm). Im Cloud-Shell-Terminal ist die Shell interaktiv, Schritt 5 sollte also laufen (vermutet, nicht im Terminal ausgeführt).
- Shell `/bin/bash`, also kein zsh-Problem.

Nicht geprüft: die Schritte selbst in der Cloud Shell (insbesondere `execute-sql` gegen eine echte Instanz von dort aus und Schritt 5 im Cloud-Shell-Terminal). Die Anleitung bleibt unverändert; ihre Aussage (Cloud Shell hat `gcloud`, `node`, `jq`, Beta-Komponente) passt zu den Beobachtungen.

## Schritt 11: Proxy

- `gcloud run deploy … :0.1.1` → `weldall-discovery-proxy-00002-gl4`, 100 % Traffic (9 s).
- `update-traffic --to-revisions weldall-discovery-proxy-00001-k27=100` → 100 % auf 00001, Prüfungen aus Schritt 8 bestanden.
- Erneutes Deploy während des Pins: neue Revision bekommt `0 percent` (beobachtet), Traffic bleibt auf 00001. Aussage der Anleitung bestätigt.
- `--to-latest` → 100 % `LATEST`, Prüfungen bestanden.

## Eigene Domain (nur gelesen)

Unklar oder irreführend für Leser ohne Vorwissen:

1. Schritt 1 aktiviert `compute.googleapis.com` nicht; Adresse, NEG, Zertifikat und Load Balancer brauchen es (beobachtet im leeren Projekt: `API [compute.googleapis.com] not enabled`).
2. Die Reihenfolge sagt nicht ausdrücklich, dass in `service.yaml` vor Schritt 6 die Annotation `run.googleapis.com/ingress` auf `internal-and-cloud-load-balancing` zu setzen ist; das steht nur in der Bauteilliste darüber.
3. Wo Punkt 1 ("Reserve the address") in der Schrittfolge sitzt, ist offen ("Continue with steps 4 to 6 meanwhile" setzt 1 bis 3 voraus). Die NEG auf den Dienst `weldall` setzt Schritt 6 voraus; ob man die NEG vor dem Dienst anlegen kann, sagt die Seite nicht.
4. Die Bauteilliste nennt nicht alle Ressourcen, die ein Leser ohne Terraform anlegen muss (Backend-Service, URL-Map, Ziel-HTTPS-Proxy, Weiterleitungsregel; für die HTTP-Umleitung eine zweite URL-Map, ein Ziel-HTTP-Proxy und eine Weiterleitungsregel auf derselben Adresse).
5. Die laufenden Kosten des Load Balancers (Weiterleitungsregel) erwähnt die Seite nicht.
6. Schritt 7 und 8 sind mit eigener Domain erst nach dem Zertifikat sinnvoll; das steht erst in Punkt 4/5 der Reihenfolge.

Keine Änderung an diesem Abschnitt vorgenommen.

## Aufräumen

Gelöscht (15:52:09–15:54:20): Cloud-Run-Dienste `weldall` und `weldall-discovery-proxy`, Instanz `weldall-db` (ohne Final Backup, Standard), 7 Secrets, Projekt-Bindungen `roles/cloudsql.client` und `roles/cloudsql.instanceUser` für `weldall-run`, Dienstkonten `weldall-run` und `weldall-proxy-run`.

Geprüft danach: `gcloud run services list` leer, `gcloud sql instances list` leer, `gcloud sql backups list` → `Listed 0 items.`, `gcloud secrets list` leer, keine IAM-Bindung mit `weldall`, Artifact Registry leer, Compute API nicht aktiviert. Übrig: Dienstkonto `310084974482-compute@developer.gserviceaccount.com` (Compute-Standardkonto, von Google automatisch angelegt, nicht von diesem Test; vermutet beim Aktivieren von Cloud Run), die aktivierten APIs und die Logs (keine laufenden Kosten erwartet). Projekt nicht gelöscht.

Befehle, die funktioniert haben (Vorschlag für einen Abschnitt "Remove the deployment"):

```sh
gcloud run services delete weldall --region "$REGION" --quiet
gcloud run services delete weldall-discovery-proxy --region "$REGION" --quiet
gcloud sql instances delete weldall-db --quiet   # löscht auch alle Backups der Instanz
for name in weldall-better-auth-secret weldall-setup-token weldall-credential-encryption-key \
            weldall-connector-kek weldall-signing-private-jwk weldall-signing-public-jwk \
            weldall-signing-kid; do
  gcloud secrets delete "$name" --quiet
done
for role in roles/cloudsql.client roles/cloudsql.instanceUser; do
  gcloud projects remove-iam-policy-binding "$PROJECT" \
    --member "serviceAccount:weldall-run@${PROJECT}.iam.gserviceaccount.com" \
    --role "$role" --condition=None
done
gcloud iam service-accounts delete "weldall-run@${PROJECT}.iam.gserviceaccount.com" --quiet
gcloud iam service-accounts delete "weldall-proxy-run@${PROJECT}.iam.gserviceaccount.com" --quiet
```

Nicht in die Anleitung eingefügt (Entscheidung offen, siehe unten).

## Korrekturen an der Anleitung (EN und DE gleich)

1. **Hinweis "Grant before the first start"**: richtiger Fehler für den Start ohne Grant (`permission denied for schema public`), Rückweg mit Befehlen für beide Fälle, Hinweis, dass `replace` mit unveränderter Datei keine neue Revision anlegt, Label-Befehl dafür.
2. **Schritt 7, Log-Abfrage**: auf die neueste Revision beschränkt; vorher zeigte sie nach Upgrade, Neustart oder Fehlerfall die ältesten 200 Einträge statt des aktuellen Starts. Mit Verweis auf den Hinweis bei Fehlern.
3. **Schritt 10.4**: Verweis auf Schritt 7 statt eigener Log-Abfrage; fertiger Befehlsblock für den lesenden Schema-Nachweis über die Data API mit `pg_read_all_data`.

`docker.mdx` und `installer.mdx` (EN/DE) brauchten keine Änderung: `docker.mdx` nennt schon "a user without schema permissions" als Ursache und `P3018`/`P3009` mit `migrate resolve` (auf Cloud Run ohne Shell im Container nicht nutzbar, deshalb dort der Weg über das Neuanlegen der Datenbank).

`pnpm format:check`: bestanden. `pnpm --filter @weldall/docs build`: 43 Seiten, 0 Fehler, 0 Warnungen; neue Anker (`#4-create-the-database-user-and-grant-it-the-schema`, `#4-datenbanknutzer-anlegen-und-rechte-am-schema-vergeben`) im gebauten HTML vorhanden. `dist` entfernt. `git diff --stat` zeigt nur die sechs Doku-Dateien.

## Nicht geprüft

- Installer, Login, CLI-Sitzungen, Verhalten von Sitzungen über den Restore (Vorgabe; die Datenbank enthielt keine Installation, der Rollback-Nachweis stützt sich auf das Schema).
- Die Schritte in der Cloud Shell selbst (nur Versionen und Hilfe dort geprüft).
- `gcloud config set project` (durch `CLOUDSDK_CORE_PROJECT` ersetzt).
- Ein echter Versionswechsel des Discovery Proxys (nur 0.1.1 verfügbar).
- Fall A mit Grant und Neustart ohne Neuanlegen der Datenbank.
- Eigene Domain.
- Audit-Logs (`DATA_WRITE`) für den Grant.
