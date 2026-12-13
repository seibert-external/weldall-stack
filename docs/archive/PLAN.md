# Plan: Weldall beim Kunden betreiben (INV-132)

Stand: 2026-11-23. Ticket: https://seibertgroup.atlassian.net/browse/INV-132
Verwandt: INV-134 (Entra-Login), INV-186 (Customer Pack, Client zeigt auf Kundenserver), INV-197 (Referenzumgebung).

## Ziel

Ein Kunde betreibt den Weldall-Server in seinem eigenen Google-Cloud-Projekt, mit eigener Datenbank, eigenen Secrets und eigener Domain. Pilot ist PAYBACK: Cloud Run, EU-Region, Terraform, Cloud SQL ohne Passwort.

Fertig ist INV-132, wenn:

1. der Server die Datenbank ohne Passwort über seine Cloud-Identität erreicht,
2. ein Terraform-Modul die komplette Umgebung aufbaut,
3. der Server unter einer eigenen Domain läuft,
4. wir Setup, Backup, Upgrade und Rollback einmal vollständig in unserer Referenzumgebung durchgespielt haben,
5. die Doku das alles beschreibt,
6. feststeht, wie Updates zum Kunden kommen.

## Ausgangslage

Geprüft im Repo `~/Code/weldall` (Branch `feat/inv-134-entra-id-login`):

- `apps/docs/src/content/docs/google-cloud.mdx` (und `de/google-cloud.mdx`) beschreibt Setup, Backup, Upgrade und Rollback mit `gcloud`. Sie nutzt ein Datenbankpasswort in `POSTGRES_URL` und die `run.app`-URL.
- Prisma liest `POSTGRES_URL` direkt (`packages/db/prisma/schema.prisma`). `entrypoint.sh` führt bei jedem Start `prisma migrate deploy` aus und startet danach den Server.
- Die Migrationen brauchen keine PostgreSQL-Extensions. Die Baseline enthält nur `CREATE SCHEMA IF NOT EXISTS "public"`.
- Im Repo gibt es kein Terraform.
- Weldall läuft als genau eine Instanz (`docker.mdx`, Abschnitt "Why exactly one Weldall container").
- `~/Code/weldall-docker-images/gcp-testlauf.md` ist das Protokoll des ersten Durchlaufs im Projekt `weldall-test`.

## Arbeitsteilung

Du führst alles aus, was in deinem Google-Cloud-Konto passiert. Ich bereite Befehle, Skripte und Terraform vor, werte Ausgaben und Logs aus und schreibe Code und Doku.

## Was du vorab brauchst

- Ein leeres Google-Cloud-Projekt mit Billing und Owner-Rolle, nur für die Referenzumgebung (Vorschlag: `weldall-reference`). Das alte `weldall-test` nicht wiederverwenden, damit wir wirklich bei null anfangen.
- Eine Subdomain, deren DNS du setzen kannst (zum Beispiel `weldall-ref.<domain>`).
- Lokal `gcloud` (angemeldet) und `terraform` ab Version 1.9.
- Eine Entra-App-Registrierung für den Login-Test in Phase 4.

Kosten: Cloud SQL `db-f1-micro` und ein Load Balancer laufen dauerhaft, zusammen grob 30 bis 40 Euro im Monat. Nach dem Durchlauf bauen wir die Umgebung mit `terraform destroy` wieder ab.

---

## Phase 1: Passwortloser Datenbankzugriff, von Hand

Das ist das größte technische Risiko, deshalb zuerst und ohne Terraform.

### Ansatz

Der Cloud SQL Auth Proxy läuft als zweiter Container (Sidecar) im selben Cloud-Run-Service und meldet sich mit `--auto-iam-authn` als Service Account `weldall-run` an der Datenbank an. Weldall verbindet sich mit `127.0.0.1:5432` ohne Passwort.

Am Weldall-Code und am Image ändert sich nichts. Die eingebaute Cloud-SQL-Anbindung von Cloud Run (`--add-cloudsql-instances`) reicht nicht, weil sie keine automatische IAM-Anmeldung macht.

Verworfen: der Cloud SQL Node Connector im Code. Er würde das Image an Google Cloud binden und müsste zusätzlich `prisma migrate deploy` im Entrypoint abdecken.

### Schritte

1. APIs einschalten wie in der Anleitung, Schritt 1.
2. Instanz anlegen wie in Schritt 2, zusätzlich mit `--database-flags cloudsql.iam_authentication=on`.
3. Service Accounts anlegen wie in Schritt 4. `weldall-run` bekommt `roles/cloudsql.client` und zusätzlich `roles/cloudsql.instanceUser`.
4. Datenbanknutzer als IAM-Nutzer anlegen:
   `gcloud sql users create weldall-run@PROJECT.iam --instance weldall-db --type cloud_iam_service_account`
5. Einmaliger Grant, damit die Migrationen Tabellen anlegen dürfen (siehe "Zu klären" unten):
   `GRANT ALL ON SCHEMA public TO "weldall-run@PROJECT.iam";`
6. Secrets anlegen wie in Schritt 5, aber ohne `weldall-postgres-url`.
7. Den Service als YAML beschreiben und mit `gcloud run services replace` ausrollen. Die Datei lege ich hier als `phase1/service.yaml` ab:
   - Container `weldall`: Image, Port 3000, Secrets wie bisher, dazu als normale Umgebungsvariable
     `POSTGRES_URL=postgresql://weldall-run%40PROJECT.iam@127.0.0.1:5432/weldall`
   - Container `cloud-sql-proxy`: Image `gcr.io/cloud-sql-connectors/cloud-sql-proxy` mit fester Version, Argumente `--auto-iam-authn --health-check --http-address=0.0.0.0 --port=5432 PROJECT:REGION:weldall-db`, Startup-Probe auf `/startup`.
   - `weldall` hängt per Container-Abhängigkeit vom Proxy ab, damit der Proxy bereit ist, bevor der Entrypoint migriert.
   - `maxScale: 1`, Liveness-Probe wie bisher.
8. Prüfen wie in Schritt 7 der Anleitung: Issuer stimmt, Log zeigt alle Migrationen und `Weldall server initialized`.

### Zu klären in dieser Phase

- **Wer führt den Grant aus?** Ein IAM-Datenbanknutzer ist kein `cloudsqlsuperuser` und darf im Schema `public` zunächst nichts anlegen. Kandidaten: (a) der eingebaute Nutzer `postgres` mit einem Einmalpasswort, das danach verworfen wird, (b) ein menschlicher IAM-Nutzer mit `cloudsqlsuperuser`, (c) der Terraform-Provider `postgresql`. Das Ergebnis muss für PAYBACK akzeptabel sein, denn auch ein Einmalpasswort ist ein Passwort.
- **Reicht `GRANT ALL ON SCHEMA public`**, oder verlangt `prisma migrate deploy` mehr (zum Beispiel wegen `CREATE SCHEMA IF NOT EXISTS "public"` in der Baseline)?
- **Greift die Startreihenfolge** zuverlässig, auch bei einem Kaltstart?
- **Netzweg:** Der Proxy geht standardmäßig über die öffentliche IP der Instanz (verschlüsselt, ohne freigeschaltete Netze). Falls PAYBACK eine private IP verlangt, kommen ein VPC und Direct VPC Egress dazu. Das bei PAYBACK erfragen.

### Ergebnis

Ein laufender Service ohne Datenbankpasswort und ein kurzes Protokoll `phase1/protokoll.md` mit den Befehlen, die tatsächlich funktioniert haben, und den Antworten auf die vier Fragen.

**Abbruchkriterium:** Scheitert der Sidecar-Weg an der Startreihenfolge oder an Prisma, bewerten wir den Node Connector neu. Das wäre eine Codeänderung am Server und braucht eine eigene Abstimmung.

---

## Phase 2: Terraform-Modul

### Ablageort

- Das Modul kommt ins Weldall-Repo unter `deploy/terraform/google-cloud/`, als Referenz, die ein Kunde kopieren oder einbinden kann. Der Ort ist ein Vorschlag und mit Jonathan abzustimmen, weil das Repo öffentlich ist.
- Die Werte unserer Referenzumgebung (`terraform.tfvars`, Backend-Konfiguration) liegen hier in `~/Code/weldall-run-at-customer/reference/` und nicht im öffentlichen Repo.
- Eigener Branch von `main`: `feat/inv-132-run-at-customer`.

### Inhalt des Moduls

| Datei | Inhalt |
|---|---|
| `variables.tf` | `project`, `region`, `weldall_version`, `proxy_version`, `domain`, `db_tier`, `deploy_discovery_proxy` |
| `services.tf` | benötigte APIs |
| `database.tf` | Cloud-SQL-Instanz mit IAM-Auth, Datenbank `weldall`, IAM-Datenbanknutzer |
| `iam.tf` | Service Accounts `weldall-run` und `weldall-proxy-run`, Rollen |
| `secrets.tf` | die sieben Secrets als leere Hüllen mit Zugriff für `weldall-run` |
| `run.tf` | Cloud-Run-Service `weldall` mit Sidecar, optional der Discovery Proxy |
| `domain.tf` | Load Balancer, Zertifikat (Phase 3) |
| `outputs.tf` | Issuer-URL, IP-Adresse für den DNS-Eintrag, Name der Instanz |
| `README.md` | Ablauf in der richtigen Reihenfolge |

### Secrets

Terraform legt nur die Secret-Hüllen an. Die Werte schreibt ein Skript `scripts/generate-secrets.sh` direkt in den Secret Manager, mit dem Node-Schnipsel aus der Anleitung. So stehen die Werte nie im Terraform-State.

Folge: Der Ablauf hat zwei Stufen, weil Cloud Run einen Service ohne Secret-Version nicht startet.

1. `terraform apply -target=...` für APIs, Datenbank, IAM und Secret-Hüllen
2. `generate-secrets.sh` und der Datenbank-Grant aus Phase 1
3. `terraform apply` für den Rest

Alternative, falls PAYBACK einen einzigen `apply` will: Secrets in Terraform erzeugen und im State akzeptieren. Das ist schwächer und deshalb nicht die Vorgabe.

### Prüfung

`terraform destroy`, danach Aufbau von null nur nach dem README. Das Ergebnis muss dem Stand aus Phase 1 entsprechen.

---

## Phase 3: Eigene Domain

1. Zuerst prüfen, ob das einfache Cloud-Run-Domain-Mapping in `europe-west3` verfügbar und für Produktion gedacht ist. Ich gehe davon aus, dass es das nicht ist.
2. Sonst: globaler Application Load Balancer mit Serverless NEG auf den Service `weldall`, von Google verwaltetes Zertifikat, feste IP-Adresse. Du setzt den DNS-A-Eintrag auf diese IP.
3. Der Cloud-Run-Service nimmt danach nur noch Verkehr über den Load Balancer an (`ingress = internal-and-cloud-load-balancing`).
4. `WELDALL_ISSUER` ist von Anfang an `https://<domain>`. Der Issuer steckt in der Callback-URL beim Identity Provider und in ausgestellten Tokens, ein späterer Wechsel ist deshalb keine Kleinigkeit.
5. Braucht der Discovery Proxy eine eigene Domain? Nur wenn Resource Server des Kunden den Hauptserver nicht direkt erreichen.

Prüfung: `curl https://<domain>/.well-known/openid-configuration` liefert den Issuer mit der Domain, die `run.app`-URL ist von außen nicht mehr erreichbar.

---

## Phase 4: Kompletter Durchlauf (INV-197)

In einem frisch aufgebauten Projekt, nur nach der Doku:

1. **Setup:** Aufbau mit Terraform wie in Phase 2 beschrieben.
2. **Installer mit Entra-Login:** nach `entra-id.md` und `installer.mdx`. Das setzt ein veröffentlichtes Image voraus, das INV-134 enthält. Ist INV-134 dann noch nicht released, bauen wir ein eigenes Image in eine Artifact Registry des Projekts.
3. **Client-Login:** `weldall config set-issuer https://<domain>` und `weldall login` gegen den Referenzserver.
4. **Backup:** `gcloud sql backups create`, ID notieren.
5. **Upgrade:** `weldall_version` in den Terraform-Variablen erhöhen, `terraform apply`, Log auf die neuen Migrationen prüfen. Dafür mit der vorletzten Version starten.
6. **Rollback:** Backup zurückspielen, alte Version per `terraform apply`. Prüfen, dass Login und Daten dem Stand vor dem Upgrade entsprechen.
7. **Abbau:** `terraform destroy`.

Ergebnis: `reference/durchlauf.md` mit Datum, Versionen, Dauer je Schritt und jedem Stolperstein.

---

## Phase 5: Doku

Im selben Branch wie das Modul, jeweils englisch und deutsch:

- `google-cloud.mdx`: Schritt 3 auf IAM-Anmeldung umstellen, Schritt 6 auf den Service mit Sidecar, neuer Abschnitt zur eigenen Domain. Die Variante mit Passwort entfällt, wenn der passwortlose Weg sich bewährt.
- Neuer Abschnitt oder neue Seite "Google Cloud mit Terraform", die auf das Modul verweist.
- Upgrade und Rollback um den Terraform-Weg ergänzen.
- Changeset nach `.changeset/README.md`, falls die Doku-Änderung eines verlangt.

Die Stolpersteine aus dem Durchlauf in Phase 4 fließen direkt in die Texte ein.

---

## Phase 6: Update-Weg

Vorschlag zur Entscheidung mit Jonathan und PAYBACK:

- Die Version ist eine Terraform-Variable. Ein Update ist eine Versionsänderung im IaC des Kunden, mit Backup davor und Prüfung danach, so wie in Phase 4 geübt.
- Wir veröffentlichen Images mit festen `X.Y.Z`-Tags auf Docker Hub (besteht schon) und Release Notes mit Hinweis auf Schemaänderungen.
- Damit ist offen, aber unkritisch, wer das Update einspielt: Der Ablauf ist für das Plattform-Team des Kunden und für uns derselbe.
- Bei PAYBACK erfragen: Darf Cloud Run Images direkt von Docker Hub ziehen, oder müssen sie über eine Artifact Registry im Kundenprojekt gespiegelt werden?

---

## Offene Entscheidungen

| Frage | Wer | Wann |
|---|---|---|
| Ablageort des Terraform-Moduls im öffentlichen Repo | Jonathan | vor Phase 2 |
| Einmal-Grant in der Datenbank: welcher Weg ist für PAYBACK akzeptabel? | PAYBACK, nach unserem Befund | nach Phase 1 |
| Private IP für Cloud SQL nötig? | PAYBACK | vor Phase 2 |
| Images von Docker Hub oder gespiegelt? | PAYBACK | vor Phase 6 |
| Wer spielt Updates ein? | Jonathan, PAYBACK | Phase 6 |
| Eine Instanz und nicht rotierbare Schlüssel: für den Kunden akzeptabel? | Jonathan, PAYBACK | parallel, keine Bauarbeit in diesem Ticket |

## Nicht Teil dieses Plans

- Entra-Login selbst (INV-134).
- Customer Pack und fest eingetragener Issuer im Client (INV-186).
- Hochverfügbarkeit mit mehreren Instanzen und Schlüsselrotation.
- Andere Clouds als Google Cloud.

## Nächster Schritt

Du legst das Projekt für die Referenzumgebung an und nennst mir Projekt-ID und Subdomain. Ich schreibe dann `phase1/service.yaml` und die Befehlsfolge für Phase 1.
