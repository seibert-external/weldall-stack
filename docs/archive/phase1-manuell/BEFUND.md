# Befund Phase 1: Annahmen gegen die Quellen geprüft

Stand: 2026-11-23. Geprüft gegen die Google-Doku (docs.cloud.google.com), den Quellcode des Cloud SQL Auth Proxy (Tag `v2.28.0`), die Prisma-Doku, den PostgreSQL-16-Quellcode und einen lokalen Versuch mit PostgreSQL 16 und Prisma 6.19.3. In Google Cloud wurde nichts ausgeführt.

Legende: **bestätigt** (in der Quelle gelesen), **falsch** (die Quelle sagt etwas anderes), **nicht belegbar** (keine Quelle gefunden, erst der echte Lauf zeigt es). Was nur der echte Lauf zeigen kann, steht je Abschnitt unter "Offen für den Lauf".

## Zusammenfassung

| # | Annahme | Ergebnis |
|---|---|---|
| 1 | YAML für Sidecar, Startup-Probe, `container-dependencies` | bestätigt, mit zwei Ergänzungen |
| 2 | Proxy-Flags, Image, Version | bestätigt; Version `2.28.0`; zwei zusätzliche Flags empfohlen |
| 3 | IAM-Anmeldung: Flag, Rollen, Nutzername | bestätigt |
| 4 | Prisma-URL ohne Passwort, `%40` | Kodierung bestätigt; "kein Passwort" lokal belegt, Prisma-Doku widerspricht formal; `sslmode=disable` gesetzt |
| 5 | `GRANT ALL ON SCHEMA public` reicht | **falsch**: zusätzlich `GRANT CREATE ON DATABASE weldall` nötig |
| 5 | Wer führt den Grant aus | neuer Weg ohne jedes Passwort gefunden: Cloud SQL Data API (`execute-sql`) |
| 6 | Proxy nutzt öffentliche IP ohne autorisierte Netze | bestätigt |

## 1. Cloud Run Multi-Container

**Bestätigt:**

- Service-YAML ist `serving.knative.dev/v1`, Container stehen unter `spec.template.spec.containers`, jeder mit optionalem `name`. Quelle: [YAML-Referenz](https://docs.cloud.google.com/run/docs/reference/yaml/v1).
- Nur der Ingress-Container darf einen Port deklarieren, und bei Sidecars gibt es keinen Standardport: "only one container can have the port exposed", "there is no default port for the ingress container". Quelle: [Deploying, Abschnitt Sidecars](https://docs.cloud.google.com/run/docs/deploying).
- Startreihenfolge per Annotation `run.googleapis.com/container-dependencies` unter **`spec.template.metadata.annotations`**, Wert ist JSON `{"abhängiger":["Abhängigkeit"]}`. Quelle: [Configure containers for services](https://docs.cloud.google.com/run/docs/configuring/services/containers), [YAML-Referenz](https://docs.cloud.google.com/run/docs/reference/yaml/v1).
- Die Abhängigkeit braucht eine Startup-Probe am Sidecar: "You must use startup healthcheck probes if you want to use this feature successfully". Ohne Probe startet der abhängige Container trotzdem, auch wenn der Sidecar nicht läuft. Der Ingress-Container hat eine TCP-Startup-Probe als Standard, Sidecars keine. Quelle: wie oben.
- `autoscaling.knative.dev/maxScale` steht ebenfalls in `spec.template.metadata.annotations` (gilt pro Revision). Quelle: YAML-Referenz.
- Secrets als Umgebungsvariable: `valueFrom.secretKeyRef` mit `name` (Secret) und `key` (Version, `latest` erlaubt). Google empfiehlt, die Version festzupinnen; die bestehende Anleitung nutzt `latest`, das habe ich übernommen. Quelle: [Secrets für Services](https://docs.cloud.google.com/run/docs/configuring/services/secrets).
- Probe-Grenzen: `periodSeconds` 1 bis 600, `timeoutSeconds` höchstens `periodSeconds`, `failureThreshold × periodSeconds` höchstens 600 s. Quelle: [Health checks](https://docs.cloud.google.com/run/docs/configuring/healthchecks). Meine Werte (Proxy 1 s × 30, Weldall 5 s × 48) liegen darin.

**Ergänzungen gegenüber dem Plan:**

- Die Seite [Known issues](https://docs.cloud.google.com/run/docs/known-issues) meldet, dass `dependsOn` für **Cloud Run instances** nicht funktioniert. Das betrifft die neue Ressource "Cloud Run instances", nicht Services. Für Services ist kein solcher Fehler gelistet. Trotzdem: Der Lauf muss die Reihenfolge im Log zeigen (siehe ABLAUF, Frage 3).
- Der Weldall-Container bekommt zusätzlich eine explizite HTTP-Startup-Probe (5 s × 48 = 4 min), wie im ersten Testlauf (`gcp-testlauf.md`, Schritt 6). Die bestehende Anleitung verlässt sich auf die Standard-TCP-Probe (240 s); die explizite Probe macht die Migrationsdauer sichtbar und begrenzt.

**Nicht belegbar (nur Blog, keine Google-Doku):**

- Ob die Startup-Probe des Sidecars den Proxy erreicht, wenn er nur auf `localhost` lauscht. Ein [Erfahrungsbericht](https://medium.com/@vladislavmarkevich/cloudsql-iam-auth-in-cloudrun-with-cloudsql-auth-proxy-sidecar-e707776ab21d) nutzt `--http-address 0.0.0.0` und zeigt eine erfolgreiche Probe auf `/startup`. Ich habe `0.0.0.0` gesetzt. Port 9090 ist von außen nicht erreichbar, weil Cloud Run nur den Port des Ingress-Containers routet.

## 2. Proxy-Flags, Image, Version

Quelle für alle Flags: [`cmd/root.go` am Tag v2.28.0](https://github.com/GoogleCloudPlatform/cloud-sql-proxy/blob/v2.28.0/cmd/root.go) (identisch mit `main` am 2026-11-23), [README](https://github.com/GoogleCloudPlatform/cloud-sql-proxy/blob/main/README.md), [Releases](https://github.com/GoogleCloudPlatform/cloud-sql-proxy/releases).

**Bestätigt:**

| Flag | Bedeutung laut Quellcode | Standard |
|---|---|---|
| `--auto-iam-authn` (`-i`) | automatische IAM-Datenbankanmeldung | aus |
| `--port` (`-p`) | erster Listener-Port | 0 = Port der Engine (Postgres 5432) |
| `--address` (`-a`) | Adresse der Listener | `127.0.0.1` |
| `--health-check` | `/startup`, `/liveness`, `/readiness` | aus |
| `--http-address` | Adresse des Health-Servers | `localhost` |
| `--http-port` | Port des Health-Servers | `9090` |

- `/startup` liefert 200, sobald der Proxy gestartet ist, sonst 503. `/liveness` liefert immer 200. `/readiness` prüft zusätzlich die Erreichbarkeit aller Instanzen.
- Image: `gcr.io/cloud-sql-connectors/cloud-sql-proxy:<version>`, Standard-Variante distroless, nicht root. Varianten `-alpine`, `-bookworm`. Regionale Spiegel `us.`, `eu.`, `asia.gcr.io/...`.
- **Version: `2.28.0`**, veröffentlicht 2026-11-11, aktuell neueste v2. Fest gepinnt im Template. (Das GitHub-Label "Latest" trägt gerade `v1.38.5`, ein Wartungsrelease der alten v1-Linie, nicht relevant.)
- Der Pfad der Startup-Probe ist `/startup`, wie im Plan angenommen.

**Zusätzlich gesetzt (nicht im Plan):**

- `--lazy-refresh`: Der Quellcode empfiehlt es ausdrücklich "in environments where the CPU may be throttled ... (e.g., Cloud Run)". Bei Request-basierter Abrechnung bekommt der Sidecar außerhalb von Requests keine CPU, dann läuft der Zertifikats-Refresh im Hintergrund nicht zuverlässig.
- `--enable-builtin-metrics=false`: Standard ist an und braucht `roles/monitoring.metricWriter`, sonst eine Warnung im Log. Ich habe die Rolle nicht vergeben und den Export abgeschaltet. Alternative: Rolle vergeben und Flag streichen.
- `--structured-logs` (JSON-Logs für Cloud Logging) und `--max-sigterm-delay=10s` (Proxy wartet nach SIGTERM bis zu 10 s auf offene Verbindungen, damit Weldall beim Herunterfahren nicht zuerst die Datenbank verliert).

## 3. IAM-Datenbankanmeldung

Quellen: [Add and manage IAM users](https://docs.cloud.google.com/sql/docs/postgres/add-manage-iam-users), [Log in using IAM](https://docs.cloud.google.com/sql/docs/postgres/iam-logins), [gcloud sql users create](https://docs.cloud.google.com/sdk/gcloud/reference/sql/users/create).

**Bestätigt:**

- Instanz-Flag `cloudsql.iam_authentication=on`.
- `roles/cloudsql.instanceUser` ist nötig für die Anmeldung (`cloudsql.instances.login`), `roles/cloudsql.client` für den Proxy (`cloudsql.instances.connect`).
- `gcloud sql users create SA --instance=INSTANCE --type=cloud_iam_service_account`.
- Nutzername: E-Mail des Service Accounts **ohne** `.gserviceaccount.com`, also `weldall-run@PROJECT.iam`. Höchstens 63 Zeichen (bei 30 Zeichen Projekt-ID sind es 46).
- Ein neuer IAM-Nutzer hat **keine** Rechte auf Datenbanken, nur was an `PUBLIC` vergeben ist.

**Neu gefunden:**

- `gcloud sql users create ... --database-roles=ROLLE,...` und `gcloud sql users assign-roles` vergeben Datenbankrollen über die Admin-API, ohne SQL-Sitzung. Erlaubt sind `cloudsqlsuperuser` und eigene Rollen, die schon in der Datenbank existieren müssen. Andere Systemrollen gehen nicht. Im lokal installierten gcloud 553 erscheint `--database-roles` nicht in der Hilfe, und `assign-roles` ist als "internal implementation detail" markiert; die Online-Referenz führt beides. **Folge: aktuelles gcloud nutzen (Cloud Shell).**
- `roles/cloudsql.instanceUser` enthält auch `cloudsql.instances.executesql` (Data API, siehe 5). Deshalb schaltet `05-grant.sh` die Data API nach dem Grant wieder ab.
- Einschränkung laut [Auth-Proxy-Doku](https://docs.cloud.google.com/sql/docs/postgres/sql-proxy): "You can't use the Cloud SQL Auth Proxy if you're using context-aware access and IAM database authentication." Bei PAYBACK erfragen, ob Context-Aware Access für Service Accounts greift.

## 4. Prisma-URL

**Bestätigt:**

- Sonderzeichen in jedem Teil der URL müssen prozentkodiert werden, `@` wird `%40`. Quelle: [Prisma, Connection URLs](https://www.prisma.io/docs/orm/reference/connection-urls).
- `sslmode` kennt `prefer` (Standard), `disable`, `require`. Quelle: [Prisma 6, PostgreSQL](https://www.prisma.io/docs/v6/orm/overview/databases/postgresql).
- Google zeigt die Proxy-Anmeldung mit `--auto-iam-authn` ohne Passwort ([Log in using IAM](https://docs.cloud.google.com/sql/docs/postgres/iam-logins)); für JDBC empfiehlt Google dort ausdrücklich `sslmode=disable` hinter dem Proxy. Ich setze `sslmode=disable`: Die Strecke zum Proxy ist lokal im Container-Netz, der Proxy verschlüsselt zu Cloud SQL mit TLS 1.3.

**Widerspruch in der Doku, lokal aufgelöst:**

- Die Prisma-6-Doku nennt das Passwort "always required". Lokal getestet: `prisma migrate deploy` (6.19.3) mit `postgresql://weldall-run%40ref.iam@127.0.0.1:55432/weldall?sslmode=disable` gegen PostgreSQL 16 ohne Passwortabfrage hat alle 23 Migrationen angewendet. URL-Parser und Login ohne Passwort funktionieren also, solange der Server kein Passwort verlangt, und genau das ist hinter dem Proxy mit `--auto-iam-authn` der Fall.

**Offen für den Lauf:** Ob der Server hinter dem Proxy tatsächlich kein Passwort anfordert. Falls doch (`password authentication failed` oder "password missing"), ist `--auto-iam-authn` nicht wirksam; nicht mit einem Dummy-Passwort überdecken, sondern Proxy-Log und Rollen prüfen.

## 5. Rechte für `prisma migrate deploy` und wer den Grant ausführt

### Welche Rechte

**Falsch im Plan:** `GRANT ALL ON SCHEMA public` reicht nicht.

- PostgreSQL 16 prüft bei `CREATE SCHEMA IF NOT EXISTS` das Recht `CREATE` auf der **Datenbank**, bevor es nachsieht, ob das Schema schon existiert. Quelle: [`schemacmds.c`, REL_16_STABLE](https://github.com/postgres/postgres/blob/REL_16_STABLE/src/backend/commands/schemacmds.c) (`object_aclcheck(... ACL_CREATE)` vor dem `if_not_exists`-Zweig).
- Lokal nachgestellt (PostgreSQL 16, Datenbank gehört einer Nicht-Superuser-Rolle `cloudsqlsuperuser`, Nutzer `weldall-run@ref.iam` ohne Rollen):
  - nur `GRANT ALL ON SCHEMA public`: `0001_baseline` scheitert mit `P3018`, `ERROR: permission denied for database weldall`.
  - zusätzlich `GRANT CREATE ON DATABASE "weldall"`: alle 23 Migrationen laufen durch, Tabellen gehören `weldall-run@ref.iam`, ein zweiter Lauf meldet `No pending migrations to apply.`

**Mindestens nötig:**

```sql
GRANT CREATE ON DATABASE "weldall" TO "weldall-run@PROJECT.iam";
GRANT ALL ON SCHEMA public TO "weldall-run@PROJECT.iam";   -- USAGE, CREATE
```

`CONNECT` auf die Datenbank hat jeder über `PUBLIC`. Weitere Rechte sind nicht nötig, weil alle Objekte danach `weldall-run` gehören. Die Migrationen brauchen keine Extensions (geprüft: kein `CREATE EXTENSION` unter `packages/db/prisma/migrations/`).

**Nebenbefund:** Startet Weldall einmal ohne diesen Grant, bleibt in `_prisma_migrations` eine fehlgeschlagene `0001_baseline` stehen, und jeder weitere Start bricht ab. Bei leerer Datenbank ist der einfachste Weg zurück: Datenbank löschen, neu anlegen, Grant wiederholen (ABLAUF, Fehlerfälle).

### Wer führt den Grant aus: Optionen

| Weg | Passwort? | Beurteilung |
|---|---|---|
| (a) Nutzer `postgres` mit Einmalpasswort, z. B. über Cloud SQL Studio oder `gcloud sql connect` | ja, kurzlebig | funktioniert sicher, aber ein Passwort existiert, und es muss danach verworfen werden |
| (b) Menschlicher IAM-Nutzer mit `cloudsqlsuperuser`, Verbindung über lokalen Proxy + `psql` | nein | braucht Proxy und `psql` beim Ausführenden |
| (c) Terraform-Provider `postgresql` | je nach Anmeldung | braucht Netzweg zur Datenbank vom Terraform-Lauf aus; erst in Phase 2 relevant |
| (d) **Menschlicher IAM-Nutzer mit `cloudsqlsuperuser` über die Cloud SQL Data API** (`gcloud beta sql instances execute-sql`) | **nein** | kein Proxy, kein `psql`, kein Netzweg; läuft in Cloud Shell |
| (e) `weldall-run` selbst bekommt `--database-roles=cloudsqlsuperuser` | nein | kein SQL nötig, aber Laufzeitkonto dauerhaft mit `CREATEROLE`, `CREATEDB` auf der ganzen Instanz |

Quellen zu (d): [Execute SQL statements using the Cloud SQL Data API](https://docs.cloud.google.com/sql/docs/postgres/executesql-instance), [gcloud sql instances execute-sql](https://docs.cloud.google.com/sdk/gcloud/reference/sql/instances/execute-sql). Belegt ist: Die Data API ist standardmäßig aus und wird mit `--data-api-access=ALLOW_DATA_API` eingeschaltet; sie unterstützt DDL; ohne `--user` meldet sie sich per IAM als der Aufrufer an; die Instanz braucht dafür IAM-Anmeldung und den Aufrufer als Datenbanknutzer; Recht `cloudsql.instances.executesql` (enthalten in `cloudsql.admin`, `cloudsql.instanceUser`, `cloudsql.studioUser`). In gcloud 553 sind `execute-sql` und `--data-api-access` nur unter `beta`; die Online-Referenz zeigt `execute-sql` ohne Präfix. Die Skripte nutzen `gcloud beta`, das in beiden Fällen geht.

### Empfehlung: (d)

`05-grant.sh` macht genau das: Data API kurz einschalten, den Ausführenden als temporären IAM-Datenbanknutzer mit `cloudsqlsuperuser` anlegen, die zwei Grants ausführen, den temporären Nutzer löschen und die Data API wieder abschalten (per `trap`, auch bei Fehlern).

Begründung:

1. **Zu keinem Zeitpunkt existiert ein Datenbankpasswort.** Das erfüllt die PAYBACK-Vorgabe wörtlich, auch für den einmaligen Schritt. (a) erfüllt sie nicht.
2. **`weldall-run` bekommt nur, was die Migrationen brauchen**, nicht `cloudsqlsuperuser` wie bei (e).
3. **Nachvollziehbar:** Jeder Schritt ist ein Admin-API-Aufruf mit der Identität des Ausführenden und steht im Cloud-Audit-Log.
4. **Kein Netzweg nötig:** funktioniert auch, wenn die Instanz später nur eine private IP hat.
5. Der temporäre Nutzer lässt sich danach löschen, ohne den Grant zu verlieren: Ein Mitglied der Eigentümerrolle vergibt Rechte im Namen der Eigentümerrolle. Lokal geprüft: Grantor ist `cloudsqlsuperuser`, `DROP ROLE` des temporären Nutzers klappt, die Migrationen laufen danach weiter.

Rückfallebene, falls (d) im Projekt nicht geht (Data API per Organisationsrichtlinie gesperrt o. ä.): (e). Sie ist ebenfalls passwortlos und in Terraform eine Zeile (`database_roles = ["cloudsqlsuperuser"]` an `google_sql_user`), gibt dem Laufzeitkonto aber deutlich mehr Rechte. Für Phase 2 gilt: (d) ist ein Skriptschritt zwischen den beiden `terraform apply`, (e) ginge ganz ohne Skript.

**Offen für den Lauf (nicht belegbar aus der Doku):**

- Wem die mit `gcloud sql databases create` angelegte Datenbank gehört. Ich nehme `cloudsqlsuperuser` an (der erste Testlauf zeigt nur, dass ein `cloudsqlsuperuser`-Mitglied darin Tabellen anlegen konnte). Die Prüfabfrage in `05-grant.sh` gibt `db_owner` und `public_owner` aus. Gehört die Datenbank jemand anderem, scheitert der Grant mit `permission denied` oder "no privileges were granted".
- Ob die Basisrolle Owner des Ausführenden reicht, um sich per IAM anzumelden und `execute-sql` zu nutzen, oder ob er zusätzlich `roles/cloudsql.instanceUser` braucht.
- Ob `gcloud beta sql instances patch --data-api-access` die Instanz neu startet (Dauer beobachten).
- Ob die Prüfabfrage (`SELECT`) über `execute-sql` geht: die Hilfe von gcloud 553 sagt "doesn't support DQL or DML statements yet", die aktuelle Doku sagt, alle Anweisungstypen gehen. Ein Fehler dort macht den Grant nicht rückgängig.

## 6. Netzweg

**Bestätigt:**

- "By default, the Proxy attempts to connect to an instance's public IP." Quelle: [Proxy-README](https://github.com/GoogleCloudPlatform/cloud-sql-proxy/blob/main/README.md). `--private-ip` und `--psc` schalten um.
- Die öffentliche IP "does not need to be added as an authorized network address"; der Proxy verbindet sich ausgehend auf Port 3307 mit TLS 1.3. Quelle: [About the Cloud SQL Auth Proxy](https://docs.cloud.google.com/sql/docs/postgres/sql-proxy).
- Die Cloud SQL Admin API muss eingeschaltet sein (Schritt 1 tut das).

**Ergänzung:** Ob `gcloud sql instances create` ohne Angabe eine öffentliche IP vergibt, sagt die Hilfe nicht ausdrücklich. `02-instance.sh` setzt deshalb `--assign-ip`. Eine Organisationsrichtlinie `constraints/sql.restrictPublicIp` würde das verhindern; das ist bei PAYBACK dieselbe Frage wie "private IP nötig?".

## Was nicht geprüft wurde

- Die Aussage des Plans, dass die eingebaute Cloud-SQL-Anbindung von Cloud Run (`--add-cloudsql-instances`) keine automatische IAM-Anmeldung kann. Nicht Teil des Auftrags; der Ansatz steht fest.
- Ob eine Organisationsrichtlinie (`constraints/iam.allowedPolicyMemberDomains`) `allUsers` als Invoker verbietet. Im Referenzprojekt beim Lauf sichtbar, bei PAYBACK zu erfragen.
