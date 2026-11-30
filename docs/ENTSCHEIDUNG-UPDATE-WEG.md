# Entscheidungsvorlage: Wie kommen Updates zum Kunden?

Für INV-132. Stand: 2026-11-30. Grundlage sind die Durchläufe in der Referenzumgebung (`docs/protokolle/`).

## Die Frage

Das Ticket verlangt: „Updates reach the customer on a clear path, whoever runs them." Offen ist dort, wer Updates einspielt: das Plattform-Team des Kunden oder wir.

## Was feststeht

Der technische Ablauf ist für beide Antworten derselbe und in der Referenzumgebung getestet.

**Update**

1. Backup der Datenbank anlegen (im Test gut eine Minute).
2. `weldall_version` in `environment/terraform.tfvars` auf die neue Version setzen.
3. `terraform apply` (im Test rund 30 Sekunden).
4. `./run.sh verify`.

Getestet mit 0.8.0 auf 0.9.0, einer Version mit Schemaänderung. Beim Wechsel schlug keiner der sekündlichen Testabrufe fehl. Die alte Version beantwortete nach der Migration noch einige Sekunden lang Anfragen auf dem neuen Schema.

**Rückweg**

1. Altes Image ausrollen.
2. Backup zurückspielen.
3. Neustart erzwingen.
4. Prüfen, auch direkt in der Datenbank.

Die Reihenfolge ist wichtig: Spielt man zuerst das Backup zurück, kann die neue Version beim nächsten Start ihre Migration wieder anwenden. Im Test dauerte der Rückweg rund 17 Minuten. Login, Administration und CLI waren davon gut 13 Minuten nicht nutzbar; die öffentlichen Schlüssel blieben erreichbar. Alles, was nach dem Backup geschrieben wurde, geht verloren.

Die Befehle stehen in der README des Moduls, Abschnitte „Upgrade" und „Rollback".

## Vorschlag

**Der Kunde spielt Updates selbst über sein Terraform ein. Wir liefern die Version, die Hinweise dazu und den getesteten Ablauf.**

Begründung:

- Die Umgebung liegt im Projekt des Kunden und wird mit seinem Terraform verwaltet. Ein Update ist dort eine Änderung an einer Zeile und läuft durch denselben Prozess wie jede andere Änderung an seiner Infrastruktur.
- Wir brauchen keinen dauerhaften Zugriff auf das Projekt des Kunden.
- Der Kunde bestimmt den Zeitpunkt und kann ein Wartungsfenster für den Fall eines Rückwegs einplanen.

Was wir dafür zusagen müssten:

- Jede Version hat einen festen Tag `X.Y.Z` auf Docker Hub. Das ist heute schon so.
- Die Release Notes nennen ausdrücklich, ob eine Version das Datenbankschema ändert. Nur dann ist der Rückweg auf das Backup angewiesen.
- Wir spielen ein Update in unserer Referenzumgebung durch, bevor wir es dem Kunden empfehlen.

**Alternative: Wir spielen Updates ein.** Dafür bräuchten wir Zugriff auf das Projekt oder auf das Terraform-Repository des Kunden, eine Vereinbarung über Zeitfenster und eine Regelung, wer bei einem Rückweg entscheidet. Technisch ändert sich nichts.

## Fragen an den Kunden

| Frage | Warum sie wichtig ist |
|---|---|
| Wer spielt Updates ein, und wer entscheidet über einen Rückweg? | Bestimmt Zugriffe und Verantwortung |
| Darf Cloud Run Images direkt von Docker Hub ziehen, oder sollen sie über eine eigene Registry kommen? | Cloud Run zieht Docker-Hub-Images über Googles Spiegel `mirror.gcr.io`. Am Veröffentlichungstag von 0.11.0 lieferte der Spiegel die neuen Tags 0.10.0 und 0.11.0 nicht („not found", vier Versuche über acht Minuten), ältere Tags schon; Ursache nicht geklärt. Über ein Artifact-Registry-Remote-Repository für Docker Hub im Projekt ging es sofort (Modulvariable `weldall_image`). Vermutet: Ohne eigene Registry kann das bei jedem Update wieder auftreten. Ein Update über das Remote-Repository ist noch nicht getestet |
| Braucht die Datenbank eine private IP? | Das Modul nutzt heute die öffentliche IP mit verschlüsselter Verbindung über den Auth Proxy. Eine private IP verlangt ein VPC und ist nicht getestet |
| Gibt es Vorgaben zu Context-Aware Access? | Laut Google verträgt sich der Auth Proxy mit IAM-Anmeldung nicht damit. Nicht getestet |
| Wie soll der Kunde von neuen Versionen erfahren? | Release Notes, Mail an das Plattform-Team oder ein anderer Weg |
| Gibt es ein Wartungsfenster für einen Rückweg von rund 20 Minuten? | In dieser Zeit ist kein Login möglich |
| Sind die Data-Access-Audit-Logs für Cloud SQL erwünscht? | Nur mit ihnen ist nachweisbar, wer den einmaligen Datenbank-Grant ausgeführt hat |

## Was noch nicht getestet ist

- Ein Update des Cloud SQL Auth Proxy (`sql_proxy_version`).
- Ein Rückweg nach einer Migration, die Spalten entfernt oder ändert. Im Test kamen nur Spalten hinzu.
- Der Rückweg bei einer größeren Datenbank. Die Dauer des Restores hängt vermutlich von der Größe ab.
- Sitzungen, die zwischen Backup und Rückweg erneuert wurden. Vermutlich müssen sich diese Nutzer neu anmelden.

## Unabhängig vom Update-Weg offen

Aus den früheren Notizen im Ticket: Weldall läuft als eine einzige Instanz, und die beiden Encryption Keys lassen sich nicht rotieren. Ob das für den Kunden annehmbar ist, sollte im selben Gespräch geklärt werden.
