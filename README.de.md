# Vaultwarden Appliance

[English](README.md) | **Deutsch**

Vaultwarden selbst hosten – mit **Caddy für HTTPS**, einem **Verwaltungsmenü**
und optionalen **E-Mail-Alarmen**. Für Raspberry Pi und Debian-basierte Systeme
im lokalen Netzwerk.

- **Vaultwarden:** Passwortverwaltung mit den offiziellen Vaultwarden- und Caddy-Container-Images.
- **Menü:** Status, Updates, Backups, Wiederherstellung und Zertifikate über `vwctl`.
- **E-Mail:** Alarme bei Problemen, Entwarnung nach Behebung und ein monatlicher Statusbericht.
- **Backups:** täglich lokal, auf Wunsch zusätzlich auf einen USB-Stick.

## Installation

Benötigt werden Debian oder Raspberry Pi OS, ARM64 oder x86-64, mindestens
2 GiB freier Speicher, sudo-Zugriff und ein freier TCP-Port 443.

```bash
curl -fsSL https://raw.githubusercontent.com/beroliv/vaultwarden-appliance/main/bootstrap.sh | sudo bash
```

Der Installer richtet die Appliance ein. Als Adresse kannst du
`vaultwarden.local` über mDNS oder einen Namen aus deinem lokalen DNS wählen,
zum Beispiel `vault.lan`. Für den DNS-Namen musst du den passenden DNS-Eintrag
selbst anlegen. Für VPN-Zugriff wird lokales DNS empfohlen.

Caddy stellt HTTPS mit einer lokalen Zertifizierungsstelle bereit. Lade das
öffentliche Zertifikat unter `https://<dein-hostname>/ca.crt` herunter und
vertraue ihm auf deinen Geräten. **Vorher den SHA-256-Fingerabdruck über eine
vertrauenswürdige SSH-Verbindung mit `vwctl cert info` vergleichen.**

Die Appliance ist für LAN/VPN gedacht. Öffentlicher Internetzugriff wird nicht eingerichtet.

## Verwaltung

```bash
vwctl
```

Das Menü bietet Status, Start/Stopp, Container-Updates, Backups,
Wiederherstellung, USB-Verwaltung, Zertifikate und E-Mail-Funktionen.
Du musst dir die einzelnen Befehle nicht merken. `vwctl help` zeigt sie bei Bedarf.

Zum Aktualisieren der Appliance-Skripte denselben curl-Befehl erneut ausführen.
Bestehende Daten und die Caddy-CA bleiben erhalten. Container-Updates werden
separat über das Menü installiert.

## E-Mail-Alarme und Monatsbericht

Die SMTP-Zugangsdaten liegen auf dem Recovery-Stick unter:

```text
secrets/vaultwarden-mail.conf
```

Ein [vollständiges Verzeichnisgerüst](examples/recovery-stick/) mit leerer
GMX-Mailvorlage liegt im Projekt. Die [Stick-Struktur](docs/RECOVERY-STICK.md)
ist separat beschrieben.
Der Stick trägt das Label `INFRA-RECOVERY` oder das frühere `NOVA-RECOVERY`.

- **Stick mit vollständigen Daten:** Der Installer übernimmt die Werte automatisch.
- **Datei fehlt:** Er legt eine leere Vorlage auf dem Stick an.
- **Kein Stick oder unvollständige Daten:** Die Installation läuft ohne E-Mail weiter.
  Bereits vorhandene Mail-Einstellungen bleiben erhalten.

Zugangsdaten nur für root lesbar speichern (`secrets/`: `0700`, Datei: `0600`)
und den Stick schützen. Der Versand verwendet geprüftes TLS.

Alle 15 Minuten werden Probleme geprüft. Neue Probleme und deren Behebung
werden gemeldet; unveränderte Probleme erzeugen keine wiederholten Mails.

Der Monatsbericht kommt am **1. um 09:00 Uhr Ortszeit**. Oben steht, ob etwas
zu tun ist. Darunter folgen Versionen und verfügbare Updates, ein erforderlicher
Neustart, Dienste und HTTPS-Erreichbarkeit, Speicherplatz sowie der letzte
verifizierte lokale und USB-Backup-Erfolg einschließlich aktueller Fehler.

Vorschau und Testmail findest du im Menü. Direkt geht es so:

```bash
sudo vwctl mail preview
sudo vwctl mail test
```

## Backups

Automatisch täglich um **02:30 Uhr Ortszeit** nach `/opt/vaultwarden/backups`.
Es bleiben die letzten **7 lokalen** und optional **30 USB-Backups** erhalten.
Der Backup-Stick mit Label `VWBACKUP` ist vom Recovery-Stick für Zugangsdaten getrennt.
Einrichtung und Wiederherstellung sind über das Menü möglich.

Backups enthalten sensible Passwortdaten und CA-Schlüssel und sind nicht verschlüsselt.
Bewahre unabhängige, geschützte Kopien auf.

## Weitere Informationen

- [Ausführliche Betriebs- und Wiederherstellungsanleitung](docs/OPERATIONS.md)
- [Technische Spezifikation](SPECIFICATION.md)
- [Aktuelle Releases](https://github.com/beroliv/vaultwarden-appliance/releases/latest)
