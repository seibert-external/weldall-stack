# Phase 6: Neuaufbau mit 0.11.0 und Login mit Microsoft Entra ID

Datum: 2026-11-30. Projekt `weldall-reference`, Region `europe-west3`, Terraform 1.5.7, Provider `hashicorp/google` 8.12.0. Weldall **0.11.0** (erste Version mit Entra-ID-Login, INV-134), Cloud SQL Auth Proxy 2.28.0, Discovery Proxy 0.1.1. Domain `8-232-140-239.sslip.io`.

Zwei Teile: Den Neuaufbau hat ein Agent ausgeführt (Teil A). Installer, Login und CLI hat die ausführende Person im Browser und im Terminal durchgespielt (Teil B); für Teil B sind keine Uhrzeiten festgehalten.

Legende: **beobachtet** = Ausgabe, Log oder Seite gesehen; **vermutet** = Schluss daraus, nicht direkt gesehen; **nicht getestet** = nicht ausgeführt.

## Ergebnis

- Das Modul baut die Umgebung mit 0.11.0 von null auf. `verify.sh` meldet "Verification passed", `terraform plan` "No changes" (beobachtet). Gesamt 34 Minuten, davon 18 min für die Cloud-SQL-Instanz und etwa 12 min für ein Image-Problem.
- Cloud Run bekam das Image `0.11.0` über Googles Docker-Hub-Spiegel `mirror.gcr.io` nicht ("not found", vier Versuche). Gelöst mit einem Artifact-Registry-Remote-Repository für Docker Hub und der neuen Modulvariable `weldall_image`. Die Ursache ist nicht geklärt.
- Login mit Entra ID funktioniert: Test-Login im Installer, erster Administrator, CLI-Login (beobachtet).
- Anders als bei Google (Durchlauf vom 2026-11-25) funktionieren mit Entra **beide** Verfahren zur Client-Authentifizierung, `client_secret_basic` (Standard des Installers) und `client_secret_post`. Der Standard passt also für einen Kunden mit Entra.
- Die Einschränkung auf E-Mail-Domains greift: Eine nicht passende Domain lässt den Test-Login scheitern, die Domain des Tenants lässt ihn durch (beobachtet).

## Teil A: Neuaufbau mit 0.11.0

13:03 bis 13:37 MEZ. Ausgangslage: State leer nach Destroy, keine Adressen, Instanzen oder Cloud-Run-Dienste im Projekt (beobachtet). Ablauf wie in Phase 4, Teil A: Adresse reservieren, Stufe 1 mit Domain und `import`-Block, Secrets, Grant, Stufe 2, Discovery Proxy, `verify.sh`.

| Zeit | Schritt | Dauer | Ergebnis (beobachtet) |
|---|---|---|---|
| 13:03:04–13:03:15 | Adresse `weldall-ip` reservieren | 11 s | neue IP `8.232.140.239` (vorher `8.233.152.65`), DNS über `sslip.io` löst auf |
| 13:03:52–13:21:49 | Stufe 1 mit Domain | **17 min 57 s** | 1 importiert, 37 neu; Instanz 17 min 48 s (in Phase 4: 10 min 46 s) |
| 13:03:58–13:21:50 | Zertifikat | 8,5 bis 18 min | `ACTIVE` gesehen um 13:21:50; genauer Zeitpunkt unbekannt (Lücke im Abfrageprotokoll) |
| 13:22:07–13:22:26 | `generate-secrets.sh` | 19 s | sieben Versionen, nur Namen ausgegeben |
| 13:22:26–13:22:37 | `grant-database.sh` | 11 s | "Grant OK", temporärer Nutzer entfernt, Data API wieder aus |
| 13:22:50–13:30:55 | Stufe 2, vier Versuche | je 20–30 s | jedes Mal `Image 'mirror.gcr.io/seibertgroup/weldall:0.11.0' not found.`, der vierte nach 5 min Warten |
| 13:31:07–13:32:52 | Wegwerf-Dienste zum Eingrenzen (danach gelöscht) | ca. 2 min | `weldall:0.10.0` und `0.11.0` "not found"; `weldall:0.9.0` und `nginx:1.27` gezogen |
| 13:32:52–13:33:09 | Artifact Registry API an, Remote-Repository `dockerhub` (Docker Hub, `europe-west3`) per gcloud | 17 s | angelegt |
| 13:33:12–13:33:48 | Wegwerf-Dienst mit dem Image aus dem Remote-Repository | 36 s | Image gezogen, Dienst gelöscht |
| 13:34:18–13:35:03 | Stufe 2 mit `weldall_image` auf das Remote-Repository | 45 s | Revision `weldall-00001-k6c`, Digest gleich dem Docker-Hub-Tag `0.11.0` |
| 13:35:32–13:36:10 | Discovery Proxy an | 38 s | 3 neu; Proxy-Image kam über `mirror.gcr.io` ohne Fehler |
| 13:36:17–13:37:25 | `verify.sh` mit `--issuer`, `--proxy-url`, `--grant-audit` | 1 min 8 s | "Verification passed" |
| 13:37 | `terraform plan` | – | "No changes" |

24 Migrationen laut Log (0.9.0 hatte 23), letzte `0023_client_policy_audit` (beobachtet).

### Image-Pull über `mirror.gcr.io`

Beobachtet:

- Der Rat aus der Modul-README (zweiter `apply`) half diesmal nicht. Vier Versuche über acht Minuten scheiterten.
- `0.10.0` (seit 2026-11-26 auf Docker Hub) scheiterte ebenfalls, `0.9.0` nicht. Die Manifeste von 0.9.0, 0.10.0 und 0.11.0 sind gleich aufgebaut (einzelnes OCI-Manifest, linux/amd64, kein Index).
- Eine direkte Abfrage des Manifests von `0.11.0` bei `mirror.gcr.io` von außerhalb Google Cloud gab 200. Cloud Run meldete trotzdem "not found".
- Über das Artifact-Registry-Remote-Repository zog Cloud Run das Image sofort. Eine zusätzliche Rolle wurde dafür nicht vergeben (Repository im selben Projekt wie der Dienst).

Vermutet: Cloud Run nutzt einen eigenen Stand des Spiegels, der neue Tags nicht nachlädt. Die Ursache ist nicht geklärt. In Phase 4 (0.8.0) war es ein einmaliger Fehler, der zweite `apply` ging.

Nicht geprüft: ob der Fehler nach einiger Zeit von selbst verschwindet, und ob er jeden Kunden mit Docker Hub bei jedem neuen Tag trifft (vermutet: ja, für Tags, die Cloud Run noch nie gezogen hat).

Das Remote-Repository ist per gcloud angelegt, nicht von Terraform verwaltet, und überlebt ein `terraform destroy`. Festgehalten sind die Flags `--mode remote-repository --remote-docker-repo DOCKER-HUB` und der Ort `europe-west3`; die vollständige Befehlszeile ist nicht protokolliert. Die Modul-README nennt einen Befehl, der aus diesen Flags und `gcloud artifacts repositories create --help` zusammengesetzt ist.

### Änderung am Modul

- `terraform/google-cloud/variables.tf`: neue Variable `weldall_image`, Standard `docker.io/seibertgroup/weldall`.
- `terraform/google-cloud/run.tf`: Das Image ist jetzt `${var.weldall_image}:${var.weldall_version}`.
- `environment/main.tf` reicht die Variable durch, mit demselben Standard; bestehende `terraform.tfvars` funktionieren unverändert.
- Ohne gesetzte Variable ändert sich nichts. Die Modul-README beschreibt die Variable und den Weg über das Remote-Repository im Troubleshooting.

## Teil B: Login mit Microsoft Entra ID

Durchgeführt von der ausführenden Person im Browser. Verwendet wurde eine vorhandene Single-Tenant-App-Registrierung in einem Test-Tenant von Seibert. Sie war früher nach der Weldall-Doku `entra-id.md` angelegt worden. Die Schritte dieser Seite zum Anlegen der App-Registrierung sind deshalb **nicht** von null nachgespielt; neu eingetragen wurde nur die Redirect URI.

Platzhalter: `<tenant-id>`, `<client-id>`, `<tenant>.onmicrosoft.com` für die Standarddomain des Tenants, `ADMIN_ACCOUNT` für das Konto der ausführenden Person.

### App-Registrierung

- Redirect URI `https://8-232-140-239.sslip.io/api/auth/callback/00000000-0000-4000-8000-000000000001` als Plattform "Web" hinzugefügt (beobachtet). Die ID am Ende ist die feste ID des ersten Login-Providers (siehe Phase 4).

### Installer

| Feld | Wert |
|---|---|
| Issuer | `https://login.microsoftonline.com/<tenant-id>/v2.0` |
| Client-ID | `<client-id>` |
| Authentifizierung am Token-Endpunkt | `client_secret_basic` (Standard des Installers) |
| Allowed email domains | leer |

Beobachtet: Test-Login bestanden, Installation abgeschlossen, der erste Administrator (`ADMIN_ACCOUNT`) ist angemeldet.

### CLI

- `WELDALL_ISSUER=https://8-232-140-239.sslip.io weldall login`: erfolgreich (beobachtet).
- `weldall whoami`: zeigt Name, E-Mail-Adresse, Host und Konto-ID (beobachtet). Die Adresse liegt in der Standarddomain `<tenant>.onmicrosoft.com` des Tenants.

Daraus geschlossen: Entra kennzeichnet Adressen in der Standarddomain `onmicrosoft.com` als verifiziert (Claim `xms_edov`), und Weldall nimmt sie an. Der Claim im Token ist hier nicht festgehalten; belegt ist, dass Weldall die Adresse übernommen hat.

### Test-Login aus der Administration

Administration > Login providers > Provider > "Test login (new tab)", jeweils mit **nicht gespeicherten** Werten im Formular. Die gespeicherte Konfiguration blieb unverändert (`client_secret_basic`, keine Domain-Einschränkung).

| Authentifizierung | Allowed email domains | Ergebnis (beobachtet) |
|---|---|---|
| `client_secret_post` | leer | "Login test passed" |
| `client_secret_post` | `example.com` (passt nicht) | "Login test failed" |
| `client_secret_post` | `<tenant>.onmicrosoft.com` | "Login test passed" |

Bei der nicht passenden Domain zeigt die Seite nur den allgemeinen Text "The test login failed. Return to the form, review the provider settings, and try again." Einen Grund nennt sie nicht. Wer die Domain falsch einträgt, erfährt also nicht, dass es an der Domain liegt.

### Vergleich mit Google (Durchlauf vom 2026-11-25)

| | Google | Entra ID |
|---|---|---|
| `client_secret_basic` | scheitert immer ("The OAuth client was not found.") | funktioniert |
| `client_secret_post` | funktioniert | funktioniert |

Bei Google lag es an der Client-ID: Die OAuth-Bibliothek kodiert `-` und `.` für Basic-Auth, Googles Token-Endpunkt dekodiert das nicht (Phase 4, aus dem Installer-Lauf gemeldet). Die Client-ID von Entra enthält ebenfalls Bindestriche, trotzdem funktioniert `client_secret_basic` (beobachtet). Vermutet: Der Token-Endpunkt von Entra dekodiert die Basic-Auth-Werte korrekt.

## Was nicht wiederholt wurde

Backup, Upgrade und Rollback hängen nicht vom Login-Provider ab und sind am 2026-11-25 mit Google als Provider gelaufen (Phase 4, Teil B, und Phase 5). Mit Entra nicht wiederholt.

## Nicht getestet

- Admin-Zustimmung (Admin Consent) durch einen Administrator des Tenants. Das Testkonto hat keine Admin-Rolle.
- Gastkonten im Tenant.
- Eine Adresse in einer Domain, die im Tenant nicht verifiziert ist.
- Rotation des Client Secrets.
- Die Schritte aus `entra-id.md` von null, also das Anlegen einer neuen App-Registrierung.
- Wie lange der Spiegel-Fehler anhält und ob er von selbst verschwindet.

## Zustand am Ende

- Weldall **0.11.0** unter <https://8-232-140-239.sslip.io>, installiert, Login über Entra ID mit `client_secret_basic`, keine Domain-Einschränkung.
- Image aus dem Artifact-Registry-Remote-Repository `dockerhub` (`europe-west3`); Repository und API `artifactregistry.googleapis.com` liegen außerhalb von Terraform.
- Discovery Proxy 0.1.1, Upstream die Domain.
- `terraform plan` leer (Stand nach Teil A; Installer und Login ändern nichts an der Infrastruktur).
