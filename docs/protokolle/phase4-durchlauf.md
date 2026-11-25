# Durchlauf Phase 4 (INV-197)

## Teil A: Abbau und Neuaufbau von null mit eigener Domain

Datum: 2026-11-25, 08:43 bis 09:07 (Zeiten MEZ, Log-Zeitstempel UTC). Projekt `weldall-reference` (Nummer 131403813695), Region `europe-west3`. gcloud 594.0.1, Terraform 1.5.7, Provider `hashicorp/google` 8.12.0, Konto mit Projektrolle Owner, Terraform-Anmeldung je Aufruf über `GOOGLE_OAUTH_ACCESS_TOKEN` (Anmeldung vor jedem zerstörenden Schritt geprüft).

Versionen: Weldall **0.8.0** (`docker.io/seibertgroup/weldall:0.8.0`, linux/amd64, auf Docker Hub vorhanden), Cloud SQL Auth Proxy 2.28.0, Discovery Proxy 0.1.1. Domain `8-233-152-65.sslip.io`.

Legende: **beobachtet** = Ausgabe oder Log gesehen; **vermutet** = Schluss daraus, nicht direkt gesehen.

**Ergebnis:** Der Destroy lief von Anfang an in einem Durchgang sauber durch (2 min 22 s). Das Modul baut die Umgebung mit Domain von null auf: Stufe 1 mit gesetzter Domain, Secrets, Grant, Stufe 2. Stufe 2 brauchte einen zweiten `apply`, weil Cloud Run das Image einmal nicht vom Docker-Hub-Mirror bekam (siehe Stolpersteine); am Modul lag das nicht. `verify.sh` lief durch, alle 22 Migrationen von 0.8.0 sind angewendet, `terraform plan` ist leer.

### Vorprüfungen

- Migrationen gezählt in `~/Code/weldall` (nur lesend): Tag `@weldall/weldall@0.8.0` hat 22 Migrationsordner, `@weldall/weldall@0.9.0` hat 23; neu ist `0022_client_policy`.
- `scripts/verify.sh` setzt keine feste Zahl voraus: es prüft `migrations found` und `All migrations have been successfully applied.` bzw. `No pending migrations to apply.`. Keine Änderung nötig.
- `terraform plan` vor dem Abbau: "No changes".

### Ablauf

| Zeit | Schritt | Dauer | Ergebnis (beobachtet) |
|---|---|---|---|
| 08:43:54 | Anmeldung, `terraform plan` | – | "No changes"; 44 Einträge im State (43 Ressourcen, 1 Datenquelle) |
| 08:44:22–08:46:44 | `terraform destroy -auto-approve` | **2 min 22 s** | "Destroy complete! Resources: 43 destroyed.", ein Durchgang, kein Fehler |
| 08:46:45 | Bestandsaufnahme nach dem Destroy | – | nichts von Weldall übrig (siehe unten) |
| 08:47:28–08:47:34 | `gcloud compute addresses create weldall-ip --global` | 6 s | `8.233.152.65`, also **dieselbe IP wie vorher** |
| 08:47:54 | `terraform.tfvars`: `deploy_services = false`, `weldall_version = "0.8.0"`; `import`-Block in `main.tf`; `terraform plan` | 3 s | 1 zu importieren, 38 neu |
| 08:48:05–08:59:10 | Stufe 1 mit Domain | **11 min 5 s** | 1 importiert, 38 neu; Instanz 10 min 46 s; Outputs `issuer_url = https://8-233-152-65.sslip.io`, `lb_ip_address = 8.233.152.65` |
| 08:48:1x–08:56:59 | Zertifikat `weldall-40bfb5ce` | ca. 8 min 50 s | `PROVISIONING` bis 08:55:57, `ACTIVE` um 08:56:59, also **vor** Stufe 2 und ohne Weldall-Service |
| 08:59:1x | `import`-Block entfernt, `fmt -check` | – | ok |
| 08:59:20–08:59:39 | `generate-secrets.sh` | 19 s | sieben Versionen, keine Werte in der Ausgabe |
| 08:59:43–09:00:06 | `grant-database.sh` | 23 s | `true true cloudsqlsuperuser pg_database_owner`, "Grant OK", temporärer Nutzer entfernt, Data API wieder aus, keine Warnung |
| 09:00:16–09:02:41 | Stufe 2 (`deploy_services = true`), 1. Versuch | 2 min 25 s | Proxy-Service und Invoker angelegt; **Weldall-Service fehlgeschlagen**: `Image 'mirror.gcr.io/seibertgroup/weldall:0.8.0' not found.` |
| 09:03:07–09:04:24 | Stufe 2, 2. Versuch (`plan` + `apply`) | 1 min 17 s | Service als tainted ersetzt, 2 neu, 1 gelöscht; Revision `weldall-00001-7k2` |
| 09:04:31–09:05:32 | `verify.sh … --issuer … --proxy-url … --grant-audit` | 1 min | "Verification passed" |
| 09:05:39 | `terraform plan` | – | "No changes" |

Gesamt vom Destroy-Start bis zum laufenden Weldall: etwa 20 Minuten.

### Destroy: Reihenfolge Datenbank und Nutzer

Beobachtet: `google_sql_database.weldall` wurde vor `google_sql_user.weldall_run` gelöscht (beide "after 0s"), danach die Instanz (1 min 52 s). Die `depends_on`-Korrektur aus Phase 2 hält damit auch in einem Destroy von Anfang an.

### Nach dem Destroy (beobachtet)

- Cloud Run: keine Services. Cloud SQL: keine Instanz. Secret Manager: keine Secrets.
- Service Accounts: nur noch der Compute-Standard-SA.
- Compute: keine Adressen, Forwarding Rules, Target-Proxies, URL Maps, Backend Services, Zertifikate, SSL-Policies, NEGs.
- Projekt-Policy: keine Bindung mit `weldall` oder `deleted:`, keine `auditConfigs`.
- Übrig wie vorgesehen: State-Bucket `gs://weldall-reference-tfstate` (Pfad `weldall/`) und die eingeschalteten APIs (`disable_on_destroy = false`), darunter `compute.googleapis.com`.

### IP zuerst, dann Domain

Für sslip.io muss die IP vor der Domain feststehen. Gelöst wie im README beschrieben (Abschnitt "Testing without a domain of your own"): Adresse per gcloud reservieren, Domain daraus bilden, Stufe 1 mit gesetzter Domain und `import`-Block, Block danach entfernen. Einen saubereren Weg gibt es mit dem Modul nicht: die Adresse hängt an `domain`, und ein Platzhalter-Name würde ein Zertifikat für einen falschen Namen anlegen. Das README beschreibt die Befehle jetzt vollständig.

Beobachtet: Die um 08:46 freigegebene Adresse kam um 08:47 bei der Neureservierung mit derselben IP `8.233.152.65` zurück, deshalb ist der sslip.io-Name unverändert. Vermutet: Zufall bzw. kurz zuvor freigegebene Adresse; darauf darf sich niemand verlassen.

**Ablauf beim echten Kunden** (Domain steht vorher fest, DNS setzt jemand anderes): Die Plattform-Person setzt `domain = "weldall.example.com"` schon in Stufe 1. Die IP bekommt sie **am Ende von Stufe 1** aus dem Modul-Output `lb_ip_address` (im README-Beispiel `terraform output weldall`). Die Adresse selbst existiert schon nach wenigen Sekunden, der Output kommt aber erst, wenn `apply` fertig ist (hier 11 min wegen der Instanz). Die IP geht mit der Bitte um einen A-Eintrag `weldall.example.com` an das DNS-Team bzw. den Verwalter der Zone; dazu die Hinweise aus dem README (kein weiterer A/AAAA-Eintrag, CAA muss `pki.goog` oder `letsencrypt.org` erlauben). Secrets, Grant und Stufe 2 laufen parallel weiter. Dieser Weg entspricht dem hier getesteten bis auf das Anlegen der Adresse (hier importiert statt vom Modul angelegt).

### Discovery Proxy und DNS in Cloud Run

Getestet mit einem Wegwerf-Service in einer eigenen Terraform-Konfiguration (Scratchpad, eigener lokaler State, gleiche Container-Definition wie `run.tf`, Service Account `weldall-proxy-run`, ohne `allUsers`, danach gelöscht).

1. **Name löst nicht auf** (Upstream `https://weldall-probe.example.invalid`), beobachtet:
   - nginx: `[emerg] host not found in upstream "weldall-probe.example.invalid"`, `Container called exit(1)`, `Default STARTUP TCP probe failed 1 time ... The instance was not started.`
   - `terraform apply` endet nach 14 s mit `Error code 9, message: The user-provided container failed to start and listen on the port defined provided by the PORT=8080 environment variable within the allocated timeout.`
   - Der Service bleibt im State als tainted (Bedingung `Ready False`).
2. **Name löst auf, Zertifikat noch `PROVISIONING`** (Upstream `https://8-233-152-65.sslip.io`, 08:49), beobachtet:
   - Der nächste `apply` ersetzt den tainted Service ("is tainted, so must be replaced"), Revision startet, `STARTUP TCP probe succeeded after 1 attempt`.
   - Anfragen an den Proxy: `502 Bad Gateway` (nginx), auch noch um 08:57 kurz nach `ACTIVE`, als HTTPS auf der Domain noch nicht antwortete und Weldall noch nicht lief.
3. **Nach aktivem Zertifikat und laufendem Weldall** (09:05), beobachtet: dieselbe Revision antwortet `200` auf `/api/oauth/jwks`. Im Log kein neuer Instanzstart seit 07:50:03 UTC, also ohne Neustart von nginx.
4. Der echte Proxy `weldall-discovery-proxy` wurde in Stufe 2 mit `deploy_discovery_proxy = true` ausgerollt, als der Name schon auflöste und das Zertifikat aktiv war: in 11 s bereit, `verify.sh` bestätigt die Antworten.

Vermutet, nicht getestet: Wird der Proxy im selben `apply` wie Weldall mit nicht auflösendem Namen ausgerollt, legt Terraform den Weldall-Service trotzdem an (unabhängige Ressourcen) und meldet am Ende nur den Fehler des Proxys.

Folge fürs README: Die Reihenfolge stimmte nicht ganz. Das Usage-Beispiel setzt `deploy_discovery_proxy = true` von Anfang an, und Schritt 3 ("stage 2 meanwhile") hätte beim Kunden ohne A-Eintrag einen fehlschlagenden `apply` ergeben. Korrigiert (siehe Änderungen).

### Prüfungen (alles beobachtet)

- **Zertifikat:** `ACTIVE`, Domain-Status `ACTIVE`, Aussteller `C=US, O=Google Trust Services, CN=WR3`, Subject `CN=8-233-152-65.sslip.io`, gültig bis 2027-02-23.
- **TLS:** 1.3 und 1.2 gehen, 1.1 abgelehnt.
- **Issuer:** `https://8-233-152-65.sslip.io`; `authorization_endpoint` und `jwks_uri` mit derselben Domain.
- **API ohne Login:** `{"error":"invalid_token","error_description":"DPoP authorization required"}`.
- **HTTP leitet um:** `301` nach `https://8-233-152-65.sslip.io:443/.well-known/openid-configuration`.
- **run.app gesperrt:** `404`; Ingress-Annotation `internal-and-cloud-load-balancing`.
- **Migrationen:** `22 migrations found in prisma/migrations`, 22 Zeilen `Applying migration` (`0001_baseline` bis `0021_iac_secret_primitives`, zweimal `0015_`), `All migrations have been successfully applied.`, `Deployment initialization completed`, `Weldall server initialized` (08:04:08 UTC).
- **Proxy vor Migrationen:** `ready for new connections` 08:03:57.453 vor `22 migrations found` 08:04:02.874.
- **Keine Fehler:** keine Einträge ab ERROR in der Revision, kein P1001/P3009/P3018/permission denied.
- **`POSTGRES_URL`:** `postgresql://weldall-run%40weldall-reference.iam@127.0.0.1:5432/weldall?sslmode=disable`, normale Variable ohne Passwort; kein Secret mit Datenbank-URL.
- **Datenbanknutzer:** nur `postgres` (BUILT_IN) und `weldall-run@weldall-reference.iam` (CLOUD_IAM_SERVICE_ACCOUNT); temporärer Admin entfernt.
- **Data API:** `DISALLOW_DATA_API`.
- **Audit-Log:** `users.create`, zwei `executeSql`, `users.delete` mit der Identität der Ausführenden seit Anlegen der Instanz; 4 Datenbank-Logins von `weldall-run`.
- **Discovery Proxy:** `oauth-authorization-server` und `jwks` identisch, GET `openid-configuration` 404, POST `jwks` 405; `WELDALL_UPSTREAM = https://8-233-152-65.sslip.io`.
- **Service:** `maxScale 1`, Container-Abhängigkeit `weldall` → `cloud-sql-proxy`, SA `weldall-run`, Images `weldall:0.8.0` und `cloud-sql-proxy:2.28.0`.
- **State ohne Secret-Werte** (nur Zählungen und Pfade ausgegeben, Datei danach gelöscht): keine `*secret_version*`-Ressource, kein Attribut `secret_data`, `payload`, `password`, `private_key` oder `root_password` mit Wert, keine `sensitive_attributes`, kein JWK-Feld `d` oder `kty`. Die Treffer der Base64-Suche sind Terraforms `private`-Metadaten (Base64 von Timeout-Einstellungen, dekodiert geprüft) und der Name einer Cipher Suite der SSL-Policy.
- **`terraform plan`:** "No changes".
- `gcloud secrets versions access` nie aufgerufen.

### Stolpersteine

1. **Image-Pull über `mirror.gcr.io` schlug einmal fehl** (beobachtet): Stufe 2 meldete `Image 'mirror.gcr.io/seibertgroup/weldall:0.8.0' not found.`, obwohl das Manifest auf Docker Hub direkt mit 200 abrufbar war. Der Wiederholungs-`apply` 40 s später lief durch. Es startete kein Container, also auch keine Migration. Vermutet: vorübergehendes Problem des Mirrors (Cloud Run zieht Docker-Hub-Images über `mirror.gcr.io`), etwa weil 0.8.0 dort nicht im Cache lag. Eine direkte Abfrage von `mirror.gcr.io` ohne Anmeldung ergab nur `429`, ließ sich also nicht klären. Relevant für die offene Frage "Docker Hub direkt oder gespiegelt" (PLAN, Phase 6).
2. **Tainted Service und `deletion_protection`** (vermutet, nicht getestet): Den fehlgeschlagenen Service hat Terraform ersetzt, also gelöscht und neu angelegt. Das ging hier nur, weil die Referenz `deletion_protection = false` hat. Mit dem Standard `true` würde Terraform das Löschen verweigern (so beschreibt der Provider `deletion_protection`); dann muss der Schalter für diesen einen `apply` aus. Im README unter Troubleshooting ergänzt.
3. **Zertifikat schon vor Stufe 2 aktiv, HTTPS danach noch einige Minuten nicht** (beobachtet): `ACTIVE` um 08:56:59, HTTPS-Verbindung um 08:57:09 noch `SSL_ERROR_SYSCALL`, ab spätestens 09:04 in Ordnung. HTTP (301) ging ab 08:51:39.
4. **Gleiche IP nach Neureservierung** (beobachtet), siehe oben. Der erwartete neue sslip.io-Name entfiel dadurch.
5. **`/setup` einmal aufgerufen** (beobachtet, mein Fehler): Bei der Schlussprüfung habe ich mit `curl` einen GET auf `https://8-233-152-65.sslip.io/setup` geschickt (Antwort 200). Kein Formular abgeschickt, kein Setup-Token gelesen oder gesendet; der Installer ist also nicht verbraucht (vermutet: ein GET ändert nichts an der Installation).
6. `terraform fmt` an `terraform.tfvars` war nach `sed` nötig (Spaltenabstand); kein inhaltlicher Punkt.

### Änderungen am README (Modul und Skripte unverändert)

1. **"Order for an installation whose DNS is managed by someone else":**
   - Schritt 2 nennt, wo die IP herkommt (`lb_ip_address`, im Beispiel `terraform output weldall`). Grund: Der Kunde soll wissen, an welcher Stelle er die IP bekommt.
   - Schritt 3: Stufe 2 mit `deploy_discovery_proxy = false`, solange der Name nicht auflöst (`dig +short`). Neuer Schritt 5: Proxy einschalten, sobald der A-Eintrag auflöst; Zertifikat muss nicht aktiv sein. Grund: beobachteter Fehler von `apply` bei nicht auflösendem Namen; vorher stand das nur im Fließtext und widersprach dem Usage-Beispiel.
   - Schritt 4: Zertifikat braucht den Weldall-Service nicht und kann vor Stufe 2 `ACTIVE` sein; HTTPS kann danach noch einige Minuten fehlschlagen. Grund: beobachtet.
2. **Absatz "Discovery proxy with an own domain":** beschreibt jetzt das in Cloud Run beobachtete Verhalten (Startprobe scheitert in Sekunden, genaue Fehlermeldung von `apply`, Service tainted, nächster `apply` ersetzt ihn; mit auflösendem Namen startet der Proxy auch bei `PROVISIONING`, antwortet 502 und danach ohne Neustart 200) und den Hinweis, nach einer Änderung des A-Eintrags eine neue Proxy-Revision auszurollen. Grund: Phase 3 hatte das nur lokal mit Docker belegt.
3. **"Testing without a domain of your own":** vollständige Befehle (Compute-API einschalten, Adresse reservieren und auslesen, `import`-Block, Block danach entfernen), Domain schon in Stufe 1. Grund: in Phase 3 war die Compute-API der erste Stolperstein; Ablauf so hier getestet.
4. **Troubleshooting:** neuer Punkt zu `Image 'mirror.gcr.io/...' not found` mit tainted Service und `deletion_protection`. Grund: Stolperstein 1 und 2.

README weiter englisch, ohne Projekt-ID, Beispiel-Domain `weldall.example.com` (geprüft per grep). `terraform fmt -check -recursive` im Modul sauber.

Referenz: `terraform.tfvars` jetzt `deploy_services = true`, `weldall_version = "0.8.0"`; `main.tf` wie nach Phase 3 (Import-Block wieder entfernt). Sicherungen der alten Fassungen liegen im Scratchpad der Sitzung, nicht dauerhaft.

### Was nicht geprüft wurde

- Anlegen der Adresse durch das Modul selbst in Stufe 1 (hier importiert); der Rest des Kundenwegs mit Domain in Stufe 1 ist belegt.
- Ein A-Eintrag, der erst nach Stufe 2 gesetzt wird (sslip.io löst immer sofort auf); das Proxy-Verhalten dafür ist mit dem Wegwerf-Service belegt, nicht der Zertifikatsablauf mit spätem DNS.
- `deletion_protection = true` (Standard) bei Destroy und beim Ersetzen eines tainted Service.
- Proxy und Weldall im selben `apply` mit nicht auflösendem Namen (nur einzeln).
- Installer, Login, CLI, Backup, Upgrade, Rollback (nicht Teil A).

### Hinweise für Teil B und den Login

- **Callback-URL für den Identity Provider** (aus dem Code von Tag `@weldall/weldall@0.8.0`, `login-service.ts`: `callbackUrl = ${WELDALL_ISSUER}/api/auth/callback/${id}`, erster Provider fest `00000000-0000-4000-8000-000000000001`; gleich in `installer.mdx`):
  `https://8-233-152-65.sslip.io/api/auth/callback/00000000-0000-4000-8000-000000000001`
  Das Formular des Installers zeigt sie ebenfalls an; dort vor dem Eintragen vergleichen.
- **INV-134 ist weder in 0.8.0 noch in 0.9.0** (Commit `52a5ee0` "require the Entra acct claim" ist kein Vorfahre von `@weldall/weldall@0.9.0`). Der Entra-Login nach `entra-id.md` des Branches läuft also mit dem generischen OIDC-Login dieser Versionen; ob das reicht, ist nicht geprüft.

### Zustand am Ende

- Weldall **0.8.0**, frisch, Installer unberührt: <https://8-233-152-65.sslip.io> (Issuer), Revision `weldall-00001-7k2`, run.app-URL von außen gesperrt (404).
- Load Balancer mit IP **8.233.152.65**, Zertifikat `weldall-40bfb5ce` `ACTIVE`.
- Discovery Proxy 0.1.1: <https://weldall-discovery-proxy-131403813695.europe-west3.run.app>, Revision `weldall-discovery-proxy-00001-k7s`, Upstream die Domain.
- Instanz `weldall-db` (`db-f1-micro`, Backups an, Deletion Protection aus), 22 Migrationen.
- State in `gs://weldall-reference-tfstate/weldall`, `terraform plan` leer. Wegwerf-Service `proxy-probe-nodns` gelöscht.
