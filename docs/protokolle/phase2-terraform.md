# Protokoll Phase 2: Terraform-Modul, Abbau und Neuaufbau in `weldall-reference`

Datum: 2026-11-24 (Zeiten MEZ, Log-Zeitstempel UTC). Projekt `weldall-reference` (Nummer 131403813695), Region `europe-west3`. Lokal macOS, gcloud 594.0.1 (beta 2026.11.21), Terraform 1.5.7, Provider `hashicorp/google` 8.12.0, Konto mit Projektrolle Owner. Terraform-Anmeldung je Aufruf mit `GOOGLE_OAUTH_ACCESS_TOKEN="$(gcloud auth print-access-token)"`, keine Application Default Credentials.

Legende: **beobachtet** = Ausgabe oder Log gesehen; **vermutet** = Schluss daraus, nicht direkt gesehen.

**Ergebnis:** Das Modul baut die Umgebung von null auf, zweimal hintereinander, dazwischen ein `terraform destroy`. Beide Male bestand `verify.sh` alle Prüfungen, und `terraform plan` war direkt danach leer (Exit 0). Im State stehen keine Secret-Werte. Der Grant ist im Data-Access-Audit-Log mit der Identität der Ausführenden nachweisbar. Die Umgebung läuft am Ende mit Weldall 0.9.0 und Discovery Proxy 0.1.1.

## Vorgeschichte: Anmeldung

Der erste Anlauf um 09:45 scheiterte: gcloud verlangte eine erneute Anmeldung, die nicht interaktiv möglich war. Modul, Skripte und README entstanden bis dahin offline (`fmt` und `validate` sauber). Nach `gcloud auth login` durch die Nutzerin ging es um 10:00 weiter. Vor jedem zerstörenden Schritt habe ich die Anmeldung mit `gcloud auth print-access-token` geprüft, ohne das Token auszugeben.

## Vorab geklärt (Google-Doku)

- **Instanzname:** "The deleted instance name can be reused immediately to create a new instance." (docs.cloud.google.com/sql/docs/postgres/delete-instance). Beobachtet: `weldall-db` ließ sich beide Male sofort wieder anlegen, ein anderer Name war nicht nötig.
- **Service Accounts:** Ein gleichnamiger neuer SA ist laut Doku eine neue Identität mit neuer ID und ohne die alten Bindungen. Alte Bindungen bleiben bis zu 60 Tage als `deleted:...?uid=` stehen. Beobachtet: Weil vor dem Löschen der SAs die Projektbindungen entfernt wurden (von Hand bzw. durch Terraform beim Destroy), blieben keine `deleted:`-Einträge in der Projekt-Policy.
- **Secrets:** Löschen ist laut Doku sofort und unwiderruflich. Ob der Name sofort wieder frei ist, sagt die Doku nicht. Beobachtet: Die Neuanlage unter gleichem Namen ging sofort (Terraform, 1 s je Secret).

## 1. Abbau der Phase-1-Ressourcen (von Hand, gcloud)

Vorher festgehalten (beobachtet), Phase-1-Instanz:
- `db-f1-micro`, ENTERPRISE, ZONAL, 10 GB PD_SSD
- `deletionProtectionEnabled false`, `dataApiAccess DISALLOW_DATA_API`
- **automatische Backups `enabled: false`**

| Zeit | Schritt | Ergebnis |
|---|---|---|
| 10:01:17–10:01:21 | `gcloud run services delete weldall` | gelöscht |
| 10:01:21–10:03:16 | `gcloud sql instances delete weldall-db` (inkl. Datenbank, IAM-Nutzer) | gelöscht |
| –10:03:38 | sieben Secrets `weldall-*` | gelöscht |
| –10:03:43 | Projektbindungen `cloudsql.client`, `cloudsql.instanceUser` von `weldall-run` | entfernt |
| –10:03:45 | SAs `weldall-run`, `weldall-proxy-run` | gelöscht |

Insgesamt 148 s. Kontrolle (beobachtet): kein Service, keine Instanz, keine Secrets, keine Weldall-Bindungen. `weldall-proxy-run` stand direkt danach noch in der SA-Liste und war 10 s später weg (Listenverzögerung). Nichts importiert.

## 2. Erster Aufbau nach README

| Schritt (README) | Start–Ende | Dauer | Ergebnis |
|---|---|---|---|
| 0 Bootstrap: Bucket `weldall-reference-tfstate` | 10:03:57–10:04:02 | 5 s | EUROPE-WEST3, Versionierung an, uniform access, Public Access Prevention `enforced` |
| `terraform init` (GCS-Backend) | 10:04 | < 10 s | ok |
| 1 Stufe 1 (`deploy_services = false`) | 10:04:29–10:14:09 | 9 min 40 s | 27 Ressourcen, Instanz 9 min 13 s |
| 2 `generate-secrets.sh` | 10:14:18–10:14:42 | 24 s | sieben Versionen, keine Werte in der Ausgabe |
| 3 `grant-database.sh` | 10:15:17–10:15:30 | 13 s | `true true cloudsqlsuperuser pg_database_owner`, aufgeräumt |
| 4 Stufe 2 (`deploy_services = true`) | 10:17:20–10:17:50 | 30 s | 4 Ressourcen, Weldall-Service in 21 s |
| 5 `verify.sh … --proxy-url … --grant-audit` | 10:18 | < 30 s | "Verification passed" |
| `terraform plan -detailed-exitcode` | 10:19 | – | "No changes", Exit 0 |

Beobachtet:
- `terraform init` und `plan` funktionieren mit `GOOGLE_OAUTH_ACCESS_TOKEN` auch für das GCS-Backend; im Bucket erschien der Pfad `weldall/`.
- Der Plan für Stufe 2 nach Secrets und Grant zeigte nur die 4 neuen Ressourcen, keine Änderung an der Instanz. Das Ein- und Ausschalten der Data API durch das Grant-Skript hinterlässt also keine Abweichung zu `data_api_access = "DISALLOW_DATA_API"`.
- Ein zweiter Lauf von `generate-secrets.sh` ließ alle Secrets unverändert ("has an enabled version, keeping it", weiter nur Version 1).
- Einmal brach `terraform plan` mit `tls: bad record MAC` gegen `cloudresourcemanager.googleapis.com` ab; die Wiederholung lief sauber. Vermutet: lokales Netzwerkproblem, nicht das Modul.

## 3. Destroy und zweiter Aufbau

| Schritt | Start–Ende | Dauer | Ergebnis |
|---|---|---|---|
| `terraform destroy` (1. Versuch) | 10:20:28–10:21:04 | 36 s | **Fehler** (siehe unten); Services, Secrets, Datenbank, Bindungen schon weg |
| `terraform destroy` (nach Moduländerung) | 10:21:25–10:23:28 | 2 min 3 s | 8 Ressourcen, "Destroy complete" |
| Stufe 1 | 10:23:54–10:34:16 | 10 min 22 s | 27 Ressourcen, Instanz 10 min 6 s |
| `generate-secrets.sh` | 10:34:27–10:34:49 | 22 s | sieben Versionen |
| `grant-database.sh` | 10:34:49–10:35:08 | 19 s | Grant OK, aufgeräumt |
| Stufe 2 | 10:35:15–10:37:59 | 2 min 44 s | 4 Ressourcen; davon 1 min 58 s für das Lesen von `data.google_project` |
| `verify.sh` | 10:38 | < 30 s | "Verification passed" |
| `terraform plan -detailed-exitcode` | 10:39 | – | "No changes", Exit 0 |

Nach dem Destroy (beobachtet): keine Services, keine Instanz, keine Secrets, nur noch der Compute-Standard-SA, keine Weldall-Bindungen, keine `auditConfigs` in der Projekt-Policy. APIs und State-Bucket blieben bestehen, wie vorgesehen.

Die 1 min 58 s für `data.google_project`: vermutet Netzwerk-Retries wie beim TLS-Fehler oben, nicht untersucht.

## Stolpersteine und Änderungen am Modul nach dem ersten Versuch

1. **Destroy scheiterte am IAM-Datenbanknutzer** (beobachtet): `Error 400: ... failed to delete user weldall-run@weldall-reference.iam: role "weldall-run@weldall-reference.iam" cannot be dropped because some objects depend on it Details: privileges for database weldall`.
   - Ursache: Terraform löschte Datenbank und Nutzer parallel. Solange die Datenbank existiert, hält der Nutzer dort Rechte (Grant) und besitzt die Tabellen.
   - Änderung: `google_sql_database.weldall` hat jetzt `depends_on = [google_sql_user.weldall_run]`, damit wird die Datenbank vor dem Nutzer gelöscht. Kein `deletion_policy = "ABANDON"`, weil das den Fehler nur zudecken würde.
   - Beleg: Der fortgesetzte Destroy löschte den Nutzer in 1 s. Der zweite Aufbau lief mit der Änderung.
   - Nicht geprüft: ein vollständiger Destroy mit der Änderung von Anfang an.
2. **`generate-secrets.sh`:** Bei leerer Versionsliste gab gcloud je Secret `WARNING: The following filter keys were not present in any resource : state` aus. Ergänzt um `--verbosity=error`. Fehler beim Nachschlagen brechen weiter ab (`set -e`), führen also nie zu einer zusätzlichen Version. Im zweiten Aufbau keine Warnung mehr (beobachtet).
3. **`verify.sh --grant-audit`:** Das Audit-Log gehört zum Projekt und überlebt das Löschen einer gleichnamigen Instanz. Die erste Fassung hätte deshalb auch einen Grant an einer früheren Instanz akzeptiert. Sie zählt jetzt nur Einträge seit `createTime` der aktuellen Instanz und gibt zusätzlich die Zahl der Datenbank-Logins von `weldall-run` aus.
4. **README ergänzt:**
   - Bucket-Namen sind global.
   - Bucket und APIs überleben `destroy`.
   - Neuaufbau mit `deploy_services = false` ab Stufe 1.
   - Was das Audit-Log zeigt; es enthält keinen SQL-Text.
   - Die Audit-Prüfung gilt nur seit Anlegen der Instanz.

Sonst stimmten README und Ablauf überein. Abweichung im Lauf: `terraform apply` lief mit gespeichertem Plan bzw. `-auto-approve` statt interaktiv.

Bewusste Abweichungen vom Phase-1-Stand:
- Das Modul schaltet automatische Backups ein (`db_backups_enabled = true`); Phase 1 hatte sie aus. Upgrade und Rollback brauchen ein Backup.
- Der SA `weldall-proxy-run` entsteht nur bei `deploy_discovery_proxy = true`.

## Prüfungen (Stand nach dem zweiten Aufbau, alles beobachtet)

- **Issuer:** `https://weldall-131403813695.europe-west3.run.app`, gleich der Service-URL.
- **`/api/me/skills`:** `{"error":"invalid_token","error_description":"DPoP authorization required"}`.
- **Log der Revision `weldall-00001-9nc`:**
  - Proxy `ready for new connections` 09:37:26.707
  - `23 migrations found` 09:37:32.239
  - `All migrations have been successfully applied.` 09:37:34.613
  - `Deployment initialization completed` 09:37:35.464
  - `Weldall server initialized` 09:37:36.982
- **Proxy vor Migrationen:** ja, 5,5 s Abstand. Im ersten Aufbau (Revision `weldall-00001-vhz`) 09:17:28.719 vor 09:17:33.327, alle 23 `Applying migration` einzeln sichtbar.
- **Fehler im Log:** kein `P1001`, `P3009`, `P3018` oder `permission denied`, keine Einträge mit Schweregrad ERROR oder höher.
- **`POSTGRES_URL`:** `postgresql://weldall-run%40weldall-reference.iam@127.0.0.1:5432/weldall?sslmode=disable`, normale Variable ohne Passwort.
- **Secrets:**
  - Es gibt kein Datenbank-URL-Secret, nur die sieben `weldall-*`.
  - Leserecht nur für `weldall-run` (`roles/secretmanager.secretAccessor`), stichprobenartig an `weldall-signing-private-jwk` geprüft.
  - Replikation nur in `europe-west3`.
- **Datenbanknutzer:** nur `postgres` (BUILT_IN) und `weldall-run@weldall-reference.iam` (CLOUD_IAM_SERVICE_ACCOUNT). Der temporäre Admin ist entfernt.
- **Data API:** `DISALLOW_DATA_API`.
- **Cloud-Run-Konfiguration** gleich `phase1/service.yaml.tmpl`:
  - Service Account `weldall-run`, `maxScale 1`
  - `container-dependencies {"weldall":["cloud-sql-proxy"]}`, Ingress `all`
  - Images `weldall:0.9.0` und `cloud-sql-proxy:2.28.0`
  - alle neun Proxy-Argumente, beide Probe-Paare mit identischen Werten
  - sieben Secret-Variablen
  - `allUsers` als `roles/run.invoker`
- **Discovery Proxy:** `oauth-authorization-server` und `jwks` identisch mit Weldall, GET `openid-configuration` 404, POST `jwks` 405.
- **`terraform plan`** nach beiden Aufbauten: "No changes", Exit 0. Kein `ignore_changes` im Modul.

## Secrets nicht im State (beobachtet, nur Zählungen ausgegeben)

`terraform state pull` nach beiden Aufbauten (etwa 70 KB):
- keine Ressource vom Typ `*secret_version*`
- kein Attribut `secret_data`, `payload`, `password`, `private_key` oder `root_password` mit Wert
- keine `sensitive_attributes`
- kein JWK-Feld `"d"`, kein `kty`
- keine 44-stelligen Base64- und keine 43-stelligen Base64url-Strings (die Form der erzeugten 32-Byte-Werte)
- drei UUIDs: die zwei `uid` der Cloud-Run-Services und der Common Name des Server-CA-Zertifikats, nicht der Signing-KID

`gcloud secrets versions access` wurde nie aufgerufen.

## Audit-Log (Data Access, `DATA_WRITE` für `cloudsql.googleapis.com`)

Beobachtet, zweiter Aufbau, alles mit Prinzipal `ADMIN_ACCOUNT`:
- `cloudsql.users.create` (temporärer Admin) 09:34:55
- `cloudsql.instances.executeSql` + `cloudsql.instances.login` 09:34:59 und 09:35:03
- `cloudsql.users.delete` 09:35:04

Außerdem zeigt das Log:
- das Anlegen von Nutzer und Datenbank durch Terraform,
- jeden Datenbank-Login von `weldall-run@weldall-reference.iam.gserviceaccount.com` (`cloudsql.instances.login`, 4 beim ersten Start).

Damit ist die passwortlose IAM-Anmeldung des Dienstes direkt belegt; in Phase 1 war sie nur erschlossen.

Der Request im Log enthält nur `application`, `autoIamAuthn` und `database`, **keinen SQL-Text**. Das Log zeigt also, wer wann `executeSql` aufgerufen hat, aber nicht, dass genau die zwei GRANTs liefen. Den Inhalt belegt die Prüfabfrage des Skripts.

Die Data-Access-Logs gehören zum Projekt und blieben über den Destroy hinweg erhalten. Auch der gescheiterte erste Destroy steht darin (`users.delete` 09:20:56).

## Was nicht geprüft wurde

- Ein vollständiger zweiter `terraform destroy` mit der korrigierten Reihenfolge von Anfang an (nur fortgesetzt belegt).
- `deletion_protection = true` (Standard): weder, dass ein Destroy damit scheitert, noch das Umschalten auf `false` vor dem Destroy.
- Upgrade und Rollback mit dem Modul (Phase 4).
- Kaltstart nach Leerlauf mit der Terraform-Revision (in Phase 1 geprüft, Konfiguration identisch).
- `issuer_url` mit eigener Domain (Phase 3).
- Terraform 1.9 oder neuer: lokal nur 1.5.7, nach Entscheidung kein Wechsel.
- Installer und Setup in der Oberfläche.

## Zustand am Ende

Die Umgebung läuft und wird von Terraform verwaltet. State in `gs://weldall-reference-tfstate/weldall`, `terraform.tfvars` mit `deploy_services = true`.

- Weldall 0.9.0: <https://weldall-131403813695.europe-west3.run.app>, Revision `weldall-00001-9nc`.
- Discovery Proxy 0.1.1: <https://weldall-discovery-proxy-131403813695.europe-west3.run.app>.
- Instanz `weldall-db` (`db-f1-micro`, Backups an, Deletion Protection aus).
- Data-Access-Logs (`DATA_WRITE`) für Cloud SQL an.

Die Secrets sind neu erzeugt, die Werte aus Phase 1 gibt es nicht mehr. Der Installer braucht den neuen Setup-Token.
