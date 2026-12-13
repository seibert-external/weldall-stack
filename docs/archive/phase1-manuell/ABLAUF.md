# Ablauf Phase 1: Weldall auf Cloud Run ohne Datenbankpasswort

Die Skripte bauen von Hand auf, was später das Terraform-Modul macht: Cloud SQL mit IAM-Anmeldung, Cloud Run mit dem Cloud SQL Auth Proxy als Sidecar, Weldall verbindet sich mit `127.0.0.1:5432` ohne Passwort. Hintergrund und Quellen zu jeder Entscheidung: `BEFUND.md`.

## Vorbereitung

1. In **Cloud Shell** arbeiten (hat `gcloud` mit Beta-Komponente, `node`, `jq`, `envsubst`). Lokal geht es auch, dann braucht es ein aktuelles `gcloud` mit `gcloud components install beta`; gcloud 553 kennt `--database-roles` noch nicht. Der Referenzlauf am 2026-11-23 lief lokal auf macOS mit gcloud 594.0.1 (beta 2026.11.21) ohne Änderung an den Skripten (`protokoll.md`).
2. Den Ordner `phase1/` nach Cloud Shell kopieren (z. B. Upload als Zip) und in `env.sh` `PROJECT` und `WELDALL_VERSION` setzen. Die Skripte brechen ab, solange Platzhalter drinstehen.
3. Mit dem Owner-Konto angemeldet sein: `gcloud auth login`, falls `gcloud config get-value account` leer ist.
4. Ausgaben jedes Schritts in `protokoll.md` übernehmen. Kein Skript gibt einen Secret-Wert aus.

Aufruf jeweils `./NN-name.sh` aus dem Ordner (Shebang ist bash; `zsh ./NN-name.sh` geht auch).

## Schritte

| Schritt | Skript | Dauer ca. | Wiederholbar |
|---|---|---|---|
| 1 | `01-apis.sh` | < 1 min | ja |
| 2 | `02-instance.sh` | 15 min | ja, prüft eine vorhandene Instanz |
| 3 | `03-service-accounts.sh` | < 1 min, IAM braucht danach bis zu einige Minuten | ja |
| 4 | `04-iam-db-user.sh` | < 1 min | ja |
| 5 | `05-grant.sh` | 2 bis 5 min (zwei Instanz-Patches) | ja |
| 6 | `06-secrets.sh` | < 1 min | ja, ersetzt nie ein vorhandenes Secret |
| 7 | `07-deploy.sh` | 1 bis 3 min | ja |
| 8 | `08-verify.sh` | < 1 min | ja, nur lesend |

### 1. APIs einschalten (`01-apis.sh`)

Schaltet `run`, `sqladmin`, `secretmanager` und `iam` ein, wie Schritt 1 der Anleitung. `sqladmin` braucht auch der Proxy zur Laufzeit.

**Erfolg:** Die vier Dienstnamen werden am Ende aufgelistet.

### 2. Instanz und Datenbank (`02-instance.sh`)

Legt `weldall-db` an wie Schritt 2 der Anleitung, zusätzlich mit `--database-flags cloudsql.iam_authentication=on` und `--assign-ip`. Ohne `--root-password`: Wir setzen nie ein Passwort für `postgres`. Danach die Datenbank `weldall`.

Gibt es die Instanz schon, prüft das Skript nur das IAM-Flag und bricht ab, wenn es fehlt (ein `patch --database-flags` ersetzt alle Flags, das soll niemand nebenbei tun).

**Erfolg:** Tabelle am Ende zeigt `RUNNABLE`, `POSTGRES_16`, eine IP vom Typ `PRIMARY` und das Flag `cloudsql.iam_authentication`.

### 3. Service Accounts und Rollen (`03-service-accounts.sh`)

Legt `weldall-run` und `weldall-proxy-run` an (Letzterer nur für den Discovery Proxy in späteren Phasen, ohne Rolle). `weldall-run` bekommt auf Projektebene `roles/cloudsql.client` (Proxy darf verbinden) und `roles/cloudsql.instanceUser` (darf sich per IAM anmelden).

**Erfolg:** Am Ende stehen genau diese zwei Rollen für `weldall-run`.

### 4. IAM-Datenbanknutzer (`04-iam-db-user.sh`)

`gcloud sql users create weldall-run@PROJECT.iam --type cloud_iam_service_account`. Der Name ist die E-Mail ohne `.gserviceaccount.com`. Keine Datenbankrollen: Der Nutzer bekommt nur, was Schritt 5 vergibt.

**Erfolg:** `weldall-run@PROJECT.iam` mit Typ `CLOUD_IAM_SERVICE_ACCOUNT` in der Liste.

### 5. Einmaliger Grant (`05-grant.sh`)

Ohne Datenbankpasswort, über die Cloud SQL Data API mit der Google-Identität des Ausführenden:

1. Data API auf der Instanz erlauben (standardmäßig aus).
2. Den Ausführenden als temporären IAM-Datenbanknutzer mit `cloudsqlsuperuser` anlegen.
3. Ausführen:
   ```sql
   GRANT CREATE ON DATABASE "weldall" TO "weldall-run@PROJECT.iam";
   GRANT ALL ON SCHEMA public TO "weldall-run@PROJECT.iam";
   ```
   Der erste Grant fehlte im Plan; ohne ihn scheitert die Baseline-Migration an `CREATE SCHEMA IF NOT EXISTS "public"` (BEFUND, Abschnitt 5).
4. Prüfabfrage: Rechte von `weldall-run`, Eigentümer der Datenbank und des Schemas `public`.
5. Temporären Nutzer löschen, Data API wieder sperren. Das passiert per `trap` auch, wenn ein Schritt scheitert.

Schlägt `execute-sql` direkt nach dem Anlegen des Nutzers fehl, versucht das Skript es bis zu sechsmal im Abstand von 20 s (IAM-Weitergabe).

**Erfolg:** Beide `GRANT` ohne Fehler; die Prüfabfrage zeigt `db_create` und `schema_create` als `true`; am Ende "Remove temporary database user" und "Disallow the Data API again" ohne `WARNING`. Kontrolle danach: `gcloud sql users list --instance weldall-db` zeigt nur noch `weldall-run@PROJECT.iam` (und ggf. `postgres`).

**Ins Protokoll:** Ausgabe der Prüfabfrage (`db_owner`, `public_owner`) und die Dauer der beiden `patch`-Aufrufe.

### 6. Secrets (`06-secrets.sh`)

Erzeugt die sieben Secrets der Anleitung (`weldall-better-auth-secret`, `weldall-setup-token`, `weldall-credential-encryption-key`, `weldall-connector-kek`, `weldall-signing-private-jwk`, `weldall-signing-public-jwk`, `weldall-signing-kid`), ohne `weldall-postgres-url`. Werte gehen über eine Temp-Datei mit Modus 600 (per `trap` gelöscht) direkt in den Secret Manager. Vorhandene Secrets bleiben unverändert; fehlt nur ein Teil des Signaturschlüssel-Trios, bricht das Skript ab. Danach Leserecht für `weldall-run` auf alle sieben.

**Erfolg:** Liste der sieben Secrets am Ende, keine Werte in der Ausgabe.

### 7. Deploy (`07-deploy.sh`)

Rendert `service.yaml.tmpl` per `envsubst` (nur `PROJECT`, `PROJECT_NUMBER`, `REGION`, `WELDALL_VERSION`) nach `service.yaml`, rollt mit `gcloud run services replace` aus und gibt `allUsers` die Rolle `roles/run.invoker`. `service.yaml` enthält keine Secret-Werte und kann ins Protokoll.

Inhalt des Service: Container `weldall` (Port 3000, `POSTGRES_URL=postgresql://weldall-run%40PROJECT.iam@127.0.0.1:5432/weldall?sslmode=disable` als normale Variable, sieben Secrets, Startup- und Liveness-Probe) und Sidecar `cloud-sql-proxy:2.28.0` mit `--auto-iam-authn`, Startup-Probe auf `/startup`. `weldall` startet erst, wenn der Proxy die Probe bestanden hat. `maxScale: 1`.

**Erfolg:** `replace` endet mit einer bereiten Revision und der URL `https://weldall-PROJECT_NUMBER.REGION.run.app`. Die Tabelle am Ende von `07-deploy.sh` zeigt in `status.url` die ältere Hash-URL (`https://weldall-<hash>-ey.a.run.app`); beide zeigen auf denselben Service, maßgeblich ist die deterministische URL, weil sie der Issuer ist. Scheitert die Revision, zeigt `gcloud` den Grund; Details im Log (siehe Fehlerfälle).

### 8. Prüfung (`08-verify.sh`)

Die Checks aus Schritt 7 der Anleitung:

- Issuer = Service-URL,
- `/api/me/skills` antwortet mit `invalid_token`,
- Log der Revision zeigt Proxy-Start, `migrations found`, `Applying migration` (beim ersten Start alle), `All migrations have been successfully applied.`, `Deployment initialization completed`, `Weldall server initialized`,
- keine Log-Einträge mit Schweregrad `ERROR`,
- `POSTGRES_URL` in der Dienstkonfiguration enthält kein Passwort.

**Erfolg:** "Verification passed". Danach den Installer öffnen wie in der Anleitung (optional in dieser Phase).

## Die vier offenen Fragen: was zu beobachten ist

### 1. Wer führt den Grant aus?

Vorschlag: Weg (d) aus BEFUND, umgesetzt in `05-grant.sh`. Beobachten und protokollieren:

- Geht `execute-sql` mit der Owner-Rolle allein, oder verlangt es zusätzlich `roles/cloudsql.instanceUser` für das eigene Konto? (Fehler wäre `cloudsql.instances.login` oder `executesql` denied.)
- Ist eine Organisationsrichtlinie im Weg (Data API, `--database-roles`)?
- Wem gehören Datenbank und Schema (`db_owner`, `public_owner`)? Erwartet: `cloudsqlsuperuser` und `pg_database_owner`.
- Startet `patch --data-api-access` die Instanz neu? (Dauer, Instanzzustand.)
- Nach dem Lauf: Im Audit-Log steht, wer den Grant ausgeführt hat. **Beobachtet im Referenzlauf (2026-11-23):** Im Admin-Activity-Log stehen nur die beiden `cloudsql.instances.update` je Patch (Data API an/aus) mit dem Konto des Ausführenden; `ExecuteSql` und das Anlegen/Löschen des temporären Nutzers stehen dort **nicht** (`gcloud logging read 'protoPayload.methodName:"ExecuteSql"'` ist leer). Dafür müssen vorher die Data-Access-Audit-Logs für Cloud SQL eingeschaltet sein (im Referenzprojekt nicht geschehen). Für PAYBACK: Data-Access-Logs für `cloudsql.googleapis.com` vor dem Grant einschalten, wenn der Nachweis gebraucht wird.

Rückfallebene, falls (d) scheitert: `gcloud sql users assign-roles weldall-run@PROJECT.iam --instance weldall-db --type cloud_iam_service_account --database-roles cloudsqlsuperuser`, dann Schritt 7. Im Protokoll festhalten, warum.

### 2. Reicht `GRANT ALL ON SCHEMA public`?

Nein, das ist schon geklärt (PostgreSQL-Quellcode und lokaler Versuch, BEFUND Abschnitt 5). Im Lauf bestätigen:

- Log zeigt alle Migrationen ohne `permission denied`.
- Gegenprobe (optional): in einer Wegwerf-Datenbank ohne `CREATE ON DATABASE` erscheint `P3018 ... permission denied for database`.

### 3. Greift die Startreihenfolge, auch beim Kaltstart?

- Im Log der ersten Revision muss die Proxy-Meldung "ready for new connections" **vor** "migrations found" stehen. Zeitstempel ins Protokoll.
- Kaltstart: Der Service skaliert ohne `minScale` auf null. Nach 15 bis 20 Minuten ohne Anfrage `curl -s -o /dev/null -w "%{http_code} %{time_total}\n" https://weldall-PROJECT_NUMBER.REGION.run.app/.well-known/openid-configuration` und danach `08-verify.sh`. Erwartet: 200, im Log eine neue Instanz mit derselben Reihenfolge und `No pending migrations to apply.`
- Neustart erzwingen ohne Wartezeit: neue Revision mit `gcloud run services replace service.yaml --region REGION` nach einer kleinen Änderung (z. B. Label in `spec.template.metadata.labels`), dann dieselbe Prüfung.
- Warnzeichen: `Can't reach database server at 127.0.0.1:5432` oder `P1001` im Weldall-Log. Das wäre das Abbruchkriterium des Plans.

### 4. Netzweg

- Der Proxy geht ohne `--private-ip` über die öffentliche IP, verschlüsselt, ohne autorisierte Netze (BEFUND, Abschnitt 6). Im Lauf bestätigen: `gcloud sql instances describe weldall-db --format="value(settings.ipConfiguration.authorizedNetworks)"` ist leer, und trotzdem verbindet sich der Proxy.
- Bei PAYBACK erfragen: private IP nötig? Ist `constraints/sql.restrictPublicIp` gesetzt? Gilt Context-Aware Access für Service Accounts (verträgt sich laut Google nicht mit Proxy plus IAM-Anmeldung)?

## Fehlerfälle

- **Weldall startete, bevor der Grant da war** (Log: `P3018`, `permission denied for database weldall`; spätere Starts scheitern an der fehlgeschlagenen Migration). Solange die Datenbank leer ist:
  ```sh
  gcloud sql databases delete weldall --instance weldall-db --quiet
  gcloud sql databases create weldall --instance weldall-db
  ./05-grant.sh && ./07-deploy.sh
  ```
- **Proxy-Log zeigt `failed to get instance` oder `403`:** Rollen aus Schritt 3 fehlen oder sind noch nicht weitergegeben. Ein paar Minuten warten, dann neue Revision.
- **Weldall-Log zeigt `password authentication failed` oder Login-Fehler für `weldall-run@PROJECT.iam`:** IAM-Flag der Instanz, `roles/cloudsql.instanceUser` und den Nutzernamen in `POSTGRES_URL` prüfen. Kein Passwort ergänzen.
- **`05-grant.sh` meldet, der Datenbanknutzer des Ausführenden existiere schon:** ein früherer Lauf hat nicht aufgeräumt. Mit `gcloud sql users delete EMAIL --instance weldall-db` entfernen und neu starten.
- **`add-iam-policy-binding ... allUsers` scheitert:** Organisationsrichtlinie `constraints/iam.allowedPolicyMemberDomains`. Im Referenzprojekt Ausnahme setzen oder Phase 3 (Load Balancer) vorziehen.

## Log von Hand lesen

```sh
gcloud logging read \
  'resource.type="cloud_run_revision" AND resource.labels.service_name="weldall"' \
  --order=asc --limit 300 --format="value(timestamp,labels,textPayload,jsonPayload.message)"
```

`labels` zeigt, aus welchem Container die Zeile stammt.
