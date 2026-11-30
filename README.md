# Weldall auf Google Cloud mit Terraform

Baut Weldall im Google-Cloud-Projekt eines Kunden auf: Cloud Run, Cloud SQL für PostgreSQL ohne Datenbankpasswort, Secret Manager und ein Load Balancer mit eigener Domain. Entstanden für INV-132 („Run Weldall at the customer"), Pilot ist PAYBACK.

**Stand: Zwischenstand (2026-11-30).** In einer Referenzumgebung durchgespielt sind Aufbau von null, eigene Domain, Abbau und Neuaufbau, Installer mit Google als Identity Provider, CLI-Login, Backup, Upgrade von 0.8.0 auf 0.9.0 und Rollback (`docs/protokolle/phase4-durchlauf.md`). Mit 0.11.0 außerdem Neuaufbau und Login mit Microsoft Entra ID: Installer, erster Administrator, CLI-Login und Einschränkung auf E-Mail-Domains (`docs/protokolle/phase6-entra.md`). Noch offen: die Übernahme der Befunde in die Weldall-Doku und der Update-Weg.

Wichtigster Befund aus dem Durchlauf: Beim Rollback zuerst das alte Image ausrollen und erst dann das Backup zurückspielen. In der umgekehrten Reihenfolge kann die neue Version beim nächsten Start ihre Migration wieder auf die zurückgespielte Datenbank anwenden. Details im Abschnitt „Rollback" der Modul-README.

Befund aus dem Neuaufbau mit 0.11.0: Cloud Run bekam die am selben Tag veröffentlichte Version über Googles Docker-Hub-Spiegel `mirror.gcr.io` nicht („not found"), auch nicht nach mehreren Versuchen; 0.10.0 ebenso, 0.9.0 dagegen schon. Die Ursache ist nicht geklärt. Über ein Artifact-Registry-Remote-Repository für Docker Hub ging es sofort. Das Modul hat dafür die Variable `weldall_image`; ohne sie zieht es wie bisher von Docker Hub. Details im Troubleshooting der Modul-README.

## Aufbau des Repos

| Pfad | Inhalt |
|---|---|
| `terraform/google-cloud/` | Das Terraform-Modul mit eigener, ausführlicher README (englisch) und drei Skripten |
| `environment/` | Eine Umgebung, die das Modul einbindet. Hier werden die Werte eingetragen |
| `docs/PLAN.md` | Der Plan mit Phasen und offenen Entscheidungen |
| `docs/protokolle/` | Was in der Referenzumgebung tatsächlich gelaufen ist, mit Dauer und Stolpersteinen |
| `docs/phase1-manuell/` | Der erste Aufbau von Hand mit `gcloud`, vor dem Modul. Nur noch zum Nachlesen |

## Werte eintragen: eine Datei

Alle Werte einer Umgebung stehen in `environment/terraform.tfvars`:

```sh
cd environment
cp terraform.tfvars.example terraform.tfvars
```

Die Vorlage erklärt jeden Wert. Die Datei enthält kein Secret und wird nicht eingecheckt. Terraform liest sie, und `./run.sh` reicht Projekt, Region, Instanz und Domain daraus an die Skripte des Moduls weiter. So muss nichts doppelt eingetragen werden.

## Ablauf

Voraussetzungen und Hintergründe stehen in `terraform/google-cloud/README.md`. Die Kurzfassung, alles im Ordner `environment/`:

1. `./run.sh bootstrap` legt einmalig den Bucket für den Terraform-State an (`PROJEKT-tfstate`).
2. `./run.sh init`
3. `terraform apply` mit `deploy_services = false`: Datenbank, Service Accounts, leere Secrets und bei gesetzter Domain die IP-Adresse entstehen. Die IP steht danach im Output `lb_ip_address` und geht an das Team, das den DNS-Eintrag setzt.
4. `./run.sh secrets` erzeugt die Secret-Werte direkt im Secret Manager. Sie stehen nie im Terraform-State.
5. `./run.sh grant` gibt dem Datenbanknutzer von Weldall einmalig die Rechte für die Migrationen. Auch dieser Schritt kommt ohne Passwort aus.
6. `deploy_services = true` in `terraform.tfvars`, dann `terraform apply`: Weldall startet.
7. `./run.sh verify` prüft das Ergebnis.
8. Den Discovery Proxy (`deploy_discovery_proxy = true`) erst einschalten, wenn der DNS-Eintrag auflöst.

Die Reihenfolge ist wichtig: Startet Weldall vor Schritt 5, bleibt eine fehlgeschlagene Migration stehen und blockiert jeden weiteren Start.

`./run.sh` ist bisher nur im Trockenlauf geprüft (`DRY_RUN=1`). Die Skripte, die es aufruft, und das Modul sind in der Referenzumgebung mehrfach echt gelaufen, dort aber direkt aufgerufen.

## Was die Protokolle an Kontonamen zeigen

In den Protokollen steht `ADMIN_ACCOUNT` für das Google-Konto der Person, die die Schritte ausgeführt hat. Die Projekt-ID `weldall-reference` und die Testadresse unter `sslip.io` gehören zur Referenzumgebung von Seibert, nicht zu einem Kunden.

## Offen

Die Tabelle „Offene Entscheidungen" in `docs/PLAN.md` nennt, was noch mit dem Kunden zu klären ist, unter anderem private IP für Cloud SQL, Images direkt von Docker Hub oder gespiegelt, und wer Updates einspielt.
