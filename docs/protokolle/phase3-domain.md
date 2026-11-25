# Protokoll Phase 3: Eigene Domain in `weldall-reference`

Datum: 2026-11-25, 00:13 bis 00:30 (Zeiten MEZ, Log-Zeitstempel UTC). Projekt `weldall-reference` (Nummer 131403813695), Region `europe-west3`. gcloud 594.0.1, Terraform 1.5.7, Provider `hashicorp/google` 8.12.0, Konto mit Projektrolle Owner, Terraform-Anmeldung je Aufruf über `GOOGLE_OAUTH_ACCESS_TOKEN`.

Legende: **beobachtet** = Ausgabe oder Log gesehen; **vermutet** = Schluss daraus, nicht direkt gesehen; **Doku** = Aussage der Google-Dokumentation.

**Ergebnis:** Weldall läuft unter <https://8-233-152-65.sslip.io> mit gültigem Zertifikat (Google Trust Services, CN `8-233-152-65.sslip.io`), der Issuer ist diese URL, HTTP leitet auf HTTPS um, die run.app-URL antwortet von außen mit 404. Der Discovery Proxy liefert beide Dokumente identisch. `verify.sh` lief durch, `terraform plan` ist leer, mit und ohne Domain. Das Zertifikat war etwa 5 bis 10 Minuten nach dem Anlegen aktiv.

## Entscheidungen mit Quelle

### Cloud-Run-Domain-Mapping: nein

Doku (<https://docs.cloud.google.com/run/docs/mapping-custom-domains>):
- "Cloud Run domain mappings are in the preview launch stage", "not production-ready", "At the moment, this option is not recommended for production services."
- Verfügbare Regionen: asia-east1, asia-northeast1, asia-southeast1, europe-north1, europe-west1, europe-west4, us-central1, us-east1, us-east4, us-west1. **europe-west3 fehlt.**
- Empfohlen ist der globale externe Application Load Balancer.

Deine Annahme stimmt: nicht verfügbar in europe-west3 und nicht für Produktion gedacht.

### Load Balancer

Nach <https://docs.cloud.google.com/load-balancing/docs/https/setup-global-ext-https-serverless>: globale IP, Serverless NEG, Backend Service, URL Map, Target HTTPS Proxy, Forwarding Rule, Schema `EXTERNAL_MANAGED`; Ingress "Internal and Cloud Load Balancing". Die HTTP-Weiterleitung ist dort nur in der Konsole beschrieben ("additional partial HTTP load balancer" auf derselben IP); im Modul als zweite URL Map mit `default_url_redirect`, HTTP-Proxy und Forwarding Rule auf Port 80. Zusätzlich eine SSL-Policy `MODERN` mit mindestens TLS 1.2 (die Standardpolicy erlaubt TLS 1.0).

### Zertifikat: klassisches Google-verwaltetes Zertifikat

Verglichen:

| | klassisch (`google_compute_managed_ssl_certificate`) | Certificate Manager, LB-Autorisierung | Certificate Manager, DNS-Autorisierung |
|---|---|---|---|
| DNS-Einträge beim Kunden | nur A | nur A | A **und** dauerhaft ein CNAME |
| Ressourcen | 1 | Zertifikat, Map, Map-Eintrag, weitere API | wie links plus DNS-Autorisierung |
| Zertifikat vor dem DNS-Umzug ausstellbar | nein | nein | ja |
| Wildcard | nein | nein | ja |

Doku:
- Klassisch: A-Eintrag muss auf die IP der Forwarding Rule zeigen, Port 443 nötig, "might take up to 60 minutes", Status `PROVISIONING` bis `ACTIVE`, automatische Prüfung mit exponentiellem Backoff (<https://docs.cloud.google.com/load-balancing/docs/ssl-certificates/google-managed-certs>).
- Google "strongly recommends using Certificate Manager"; klassische Zertifikate "remain supported" mit Grenzen (15 pro Target Proxy) (<https://docs.cloud.google.com/load-balancing/docs/ssl-certificates>).
- LB-Autorisierung ist "ideal for new environments with no existing production traffic"; DNS-Autorisierung "particularly useful when you're migrating" (<https://docs.cloud.google.com/certificate-manager/docs/domain-authorization>).

Begründung: Beim Kunden setzt eine andere Abteilung den DNS-Eintrag von Hand. Klassisch braucht genau einen Eintrag (den A-Eintrag, der ohnehin nötig ist), eine Ressource und keine weitere API. Die Grenzen der klassischen Variante treffen eine einzelne neue Weldall-Domain nicht. Certificate Manager mit DNS-Autorisierung lohnt sich nur, wenn die Domain schon anderswo Verkehr hat und das Zertifikat vor dem Umzug stehen muss; das steht als Hinweis im README.

`apply` wartet nicht: beobachtet, die Zertifikatsressource war in Sekunden angelegt, `apply` endete mit Status `PROVISIONING`.

### `domain` statt `issuer_url`

`issuer_url` ist entfernt, `domain` ist die einzige Variable. Ohne Domain bleibt der Issuer die run.app-URL, mit Domain ist er `https://<domain>`. Ein frei wählbarer Issuer ohne den Load Balancer des Moduls hätte nur Sinn, wenn der Kunde einen eigenen Load Balancer betreibt; das baut das Modul nicht und steht unter "deliberately does not do". `issuer_url` war nie auf `main` (unveröffentlichtes Modul), deshalb keine Übergangslösung.

### Discovery Proxy

- `WELDALL_UPSTREAM` = Issuer, also mit Domain `https://<domain>`. Die run.app-URL ginge nicht: mit Ingress "internal and Cloud Load Balancing" gilt Verkehr von anderen Cloud-Run-Diensten nur als intern, wenn er durch ein VPC geht (Doku <https://docs.cloud.google.com/run/docs/securing/ingress>); der Proxy hat kein VPC-Egress.
- Beobachtet: Der Proxy erreicht Weldall über die Domain, also über das Internet und den Load Balancer.
- Beobachtet (lokal mit Docker, Image 0.1.1): Mit nicht auflösbarem Upstream beendet sich nginx beim Start mit `host not found in upstream`. Folge für Kunden: Proxy erst ausrollen, wenn der A-Eintrag existiert. Im README festgehalten.
- Beobachtet: Vor dem aktiven Zertifikat antwortete der Proxy mit 502 (00:21:40); danach 200.
- Eigene Domain für den Proxy: nicht gebaut, Muster im README beschrieben.

### Zweistufigkeit für sslip.io

Die IP wurde per gcloud reserviert (`weldall-ip`, global, IPv4) und mit einem `import`-Block im Root-Modul der Referenz in die Moduladresse `module.weldall.google_compute_global_address.weldall[0]` übernommen. Danach habe ich den Block entfernt (als Kommentar dokumentiert). Das Modul selbst hat dafür keine Sondervariable; beim Kunden steht die Domain vorher fest und das Modul legt die IP selbst an.

## Ablauf

| Zeit | Schritt | Dauer | Ergebnis (beobachtet) |
|---|---|---|---|
| 00:13:10 | `terraform plan` vor allen Änderungen | 10 s | "No changes" |
| 00:14:46 | Modul erweitert, `plan` ohne Domain | 30 s | **keine Ressourcenänderung**; nur Output-Änderung (siehe Stolpersteine) |
| 00:15:20 | Output-Änderung übernommen, erneuter `plan` | < 30 s | "No changes", Exit 0 |
| 00:15:24–00:16:24 | `gcloud services enable compute.googleapis.com` | 60 s | aktiviert |
| 00:16:24–00:16:31 | `gcloud compute addresses create weldall-ip --global` | 7 s | `8.233.152.65`, PREMIUM |
| 00:16:3x | `dig +short 8-233-152-65.sslip.io` (lokal und @8.8.8.8) | – | `8.233.152.65`; kein CAA-Eintrag |
| 00:17:01–00:19:03 | `terraform apply` mit Domain | 2 min 2 s | 1 importiert, 11 neu, 2 geändert; Weldall-Revision `weldall-00002-gxw`, Proxy `weldall-discovery-proxy-00002-vrp` |
| 00:19:16 | `terraform plan` | – | "No changes", Exit 0 |
| 00:19–00:21 | HTTP auf der Domain | ca. 2–4 min | anfangs 404 von Google, dann gemischt, ab ca. 00:21 durchgehend 301 |
| 00:17:07–00:27:20 | Zertifikat `weldall-40bfb5ce` | 5–10 min | 00:22:18 `PROVISIONING`, 00:27:20 `ACTIVE` (Abfrage alle 5 min) |
| 00:27:48 | `verify.sh … --issuer https://8-233-152-65.sslip.io --proxy-url … --grant-audit` | < 1 min | "Verification passed" |
| 00:28:52 | `terraform plan` (Import-Block entfernt), `fmt -check` | – | "No changes", Exit 0; kein `ignore_changes` im Modul |

Zusätzlich (beobachtet): Eine Serverless NEG lässt sich auf einen **nicht existierenden** Dienst anlegen (Test-NEG `neg-probe-nonexistent`, sofort wieder gelöscht). Damit kann der Kunde `domain` schon in Stufe 1 setzen und bekommt die IP, bevor Weldall läuft. Nicht geprüft: ein kompletter Stufe-1-Lauf mit Domain.

## Prüfungen (alles beobachtet)

- **Zertifikat:** `ACTIVE`, Domain-Status `ACTIVE`, Aussteller `C=US, O=Google Trust Services, CN=WR3`, gültig bis 2027-02-22.
- **Issuer:** `curl https://8-233-152-65.sslip.io/.well-known/openid-configuration` → `issuer`, `authorization_endpoint`, `jwks_uri` alle mit der Domain.
- **TLS:** TLS 1.3 ausgehandelt, TLS 1.2 geht, TLS 1.1 abgelehnt (`alert protocol version`).
- **HTTP → HTTPS:** `301` mit `Location: https://8-233-152-65.sslip.io:443/...`, Query bleibt erhalten; `curl -L` landet bei 200.
- **run.app gesperrt:** `https://weldall-131403813695.europe-west3.run.app/...` → `404` (Google-Fehlerseite). Ingress-Annotation `internal-and-cloud-load-balancing`.
- **API ohne Login:** `invalid_token` über die Domain.
- **Neustart Weldall** (Revision `weldall-00002-gxw`): Proxy `ready for new connections` 23:17:13.738 vor `23 migrations found` 23:17:18.567, `No pending migrations to apply.`, `Deployment initialization completed`, `Weldall server initialized` 23:17:21. Keine Einträge ab ERROR, kein P1001/P3009/P3018/permission denied.
- **Probes trotz internem Ingress:** `STARTUP HTTP probe succeeded` für `weldall` (Port 3000) und `cloud-sql-proxy` (Port 9090), Liveness ebenfalls erfolgreich. Die Doku sagt dazu nichts; beobachtet sind sie unbeeinflusst.
- **POSTGRES_URL:** `postgresql://weldall-run%40weldall-reference.iam@127.0.0.1:5432/weldall?sslmode=disable`, ohne Passwort.
- **Datenbanknutzer** nur `postgres` und `weldall-run@weldall-reference.iam`, Data API `DISALLOW_DATA_API`.
- **Discovery Proxy:** `oauth-authorization-server` und `jwks` identisch zu Weldall (über die Domain), GET `openid-configuration` 404, POST `jwks` 405. nginx-Start der neuen Revision ohne Fehler.
- **State:** keine `*secret_version*`-Ressource, kein `private_key`-Attribut (nur Zählungen ausgegeben). `gcloud secrets versions access` nie aufgerufen.
- **`terraform plan`:** leer ohne Domain (nach einmaligem Übernehmen der neuen, leeren Outputs) und leer mit Domain.

## Änderungen

Modul `terraform/google-cloud/`:
- `domain.tf` neu: Adresse `weldall-ip` (bei `deletion_protection` mit `deletion_policy = "PREVENT"`, weil der DNS-Eintrag darauf zeigt), Zertifikat `weldall-<sha1(domain)[0:8]>` mit `create_before_destroy`, SSL-Policy `weldall-tls`, NEG `weldall-neg`, Backend `weldall-backend`, URL Maps `weldall-https`/`weldall-http-redirect`, Proxies, Forwarding Rules `weldall-https`/`weldall-http`. Alles mit `count` an `domain`, unabhängig von `deploy_services`.
- `variables.tf`: `issuer_url` entfernt, `domain` neu (Validierung: Hostname in Kleinbuchstaben, ohne Schema).
- `main.tf`: Issuer aus `domain`, `compute.googleapis.com` nur mit Domain in der API-Liste (ohne Domain bleibt die Menge gleich, also kein Plan-Unterschied).
- `run.tf`: Ingress mit Domain `INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER`, sonst wie vorher; `allUsers` als Invoker bleibt (der Load Balancer leitet ohne Google-Identität weiter).
- `outputs.tf`: `lb_ip_address`, `certificate_name`, `certificate_status_command`; `issuer_url` beschreibt beide Fälle.
- `scripts/verify.sh`: alle Anfragen an den Issuer statt an die run.app-URL; mit Domain zusätzlich Weiterleitung und Sperre der run.app-URL; Proxy-Vergleich schlägt jetzt fehl, wenn beide Abrufe leer sind (vorher wären zwei fehlgeschlagene Abrufe als "identical" durchgegangen).
- `README.md`: Abschnitt "Own domain" (Reihenfolge beim Kunden, Issuer von Anfang an, Proxy und DNS, Zertifikatswahl, Domainwechsel, Proxy-Domain, Test mit sslip.io, Kosten), Voraussetzungen, Ressourcentabelle, Verify, Destroy.

Referenz: `main.tf` reicht `domain` durch, Import-Block als Kommentar; `terraform.tfvars` mit `domain = "8-233-152-65.sslip.io"`.

## Stolpersteine

1. **Compute API war aus** (beobachtet). Für die per gcloud reservierte IP musste ich sie vorab aktivieren (60 s). Beim Kunden aktiviert das Modul sie selbst, sobald `domain` gesetzt ist.
2. **Plan ohne Domain zeigte eine Output-Änderung** (beobachtet): Das Root-Modul der Referenz gibt das ganze Modul als Output aus, die drei neuen Outputs (`null`) änderten dieses Objekt. Keine Ressourcenänderung. Einmal mit `apply` übernommen, danach Exit 0. Ein Kunde mit einzelnen Outputs sieht das nicht (vermutet).
3. **404 auf der neuen IP für 2 bis 4 Minuten** nach dem `apply` (beobachtet), wechselnd mit 301. Vermutet: Verteilung der Konfiguration an die Google-Frontends.
4. **Weiterleitung nennt den Port** (beobachtet): `Location: https://HOST:443/...`. Funktional gleich; `verify.sh` akzeptiert beide Formen. Die URL-Map bietet keine Option, den Port wegzulassen (vermutet, nicht weiter untersucht).
5. **Proxy braucht auflösbaren DNS-Namen beim Start** (lokal beobachtet), siehe oben. In der Referenz kein Problem, weil sslip.io sofort auflöst.
6. **Zeitfenster ohne Erreichbarkeit** (beobachtet): Von der Umstellung (00:17) bis zum aktiven Zertifikat (00:22–00:27) war Weldall weder über run.app noch über die Domain per HTTPS erreichbar. In der Referenz ohne Folgen; beim Kunden ist das vor dem Installer, also auch ohne Folgen.
7. **sslip.io:** Das befürchtete Rate-Limit trat nicht auf; Google Trust Services hat ausgestellt.

## Zusätzliche laufende Kosten (grob)

- Forwarding Rules: Google-Preisliste laut Suche USD 0,025 pro Stunde für bis zu fünf Regeln, also für die zwei Regeln etwa **USD 18 pro Monat**. Die Preisseite selbst ließ sich nicht maschinell lesen; Zahl aus dem Suchauszug der Google-Seite, nicht direkt geprüft.
- Datenverarbeitung pro GB durch den Load Balancer: in der Referenz vernachlässigbar (vermutet: Cent-Beträge).
- Externe IPv4-Adresse: kleiner Stundenpreis (vermutet: wenige USD pro Monat), nicht geprüft.
- Zertifikat: keine eigene Gebühr bekannt, nicht geprüft.

## Was nicht geprüft wurde

- Kompletter Aufbau von null mit gesetzter Domain (Stufe 1 mit Domain, IP vor dem Dienst). Nur die NEG auf einen nicht existierenden Dienst ist einzeln belegt.
- Domainwechsel (neues Zertifikat per `create_before_destroy`).
- `deletion_protection = true` mit `deletion_policy = "PREVENT"` an der Adresse.
- Proxy-Ausfall in Cloud Run bei nicht auflösbarem Upstream (nur lokal mit Docker).
- Rücknahme der Domain (`domain = null`) in der Referenz.
- Zertifikatserneuerung.
- Login, Installer, CLI gegen die Domain (Phase 4).
- Rechte ohne Owner (README sagt nur, dass Compute-Rechte nötig sind).

## Hinweis für Phase 4

`terraform.tfvars` enthält `domain = "8-233-152-65.sslip.io"`, passend zur reservierten Adresse `weldall-ip`. Nach `terraform destroy` (mit `deletion_protection = false` wird die Adresse mit gelöscht) bekommt ein Neuaufbau eine **andere** IP, und der sslip.io-Name passt nicht mehr. Für Phase 4 also entweder die Adresse vorher wieder per gcloud reservieren und importieren wie hier, oder die Domain erst nach Stufe 1 aus der neuen IP bilden.

## Zustand am Ende

- Weldall 0.9.0: <https://8-233-152-65.sslip.io> (Issuer), run.app-URL von außen gesperrt (404), Revision `weldall-00002-gxw`.
- Discovery Proxy 0.1.1: <https://weldall-discovery-proxy-131403813695.europe-west3.run.app>, Upstream die Domain.
- Load Balancer mit IP `8.233.152.65`, Zertifikat `weldall-40bfb5ce` `ACTIVE`.
- Instanz `weldall-db` unverändert. State in `gs://weldall-reference-tfstate/weldall`, `terraform plan` leer.
