# Homelab Launcher

Der Homelab Launcher zeigt deine SSH-Geräte als Kacheln und öffnet Verbindungen in Windows Terminal.

## Voraussetzungen

Du brauchst Windows Terminal, Windows PowerShell 5.1 und den Windows-OpenSSH-Client. Prüfe den Client in PowerShell mit `ssh -V`. Für jedes Gerät brauchst du einen eingerichteten SSH-Zugang. Der Launcher speichert keine Passwörter oder privaten Schlüssel.

## Installation und Update

Lade das aktuelle Setup-ZIP aus den [Releases](../../releases) herunter, entpacke es vollständig und starte `Install.cmd`. Anschließend findest du den Launcher im Windows-Startmenü und kannst ihn an die Taskleiste anheften.

Zum Aktualisieren den Launcher schließen, das neue ZIP entpacken und `Install.cmd` erneut ausführen. Die App liegt unter `%LOCALAPPDATA%\Programs\Homelab Launcher`; deine Einstellungen bleiben erhalten.

## SSH-Datei anlegen

Die Datei heißt `config` und liegt unter `%USERPROFILE%\.ssh\config`. Sie hat keine Endung wie `.txt`. Falls bereits vorhanden, verwende sie weiter und ergänze nur deine Geräte. Andernfalls in PowerShell:

```powershell
New-Item -ItemType Directory -Force "$env:USERPROFILE\.ssh"
notepad "$env:USERPROFILE\.ssh\config"
```

Bestätige gegebenenfalls das Anlegen der Datei. Beispiel:

```sshconfig
Host mein-server
    HostName 192.0.2.10
    User mein-benutzer
    # Port 22
    # IdentityFile ~/.ssh/id_ed25519
```

Ersetze Adresse und Benutzername durch deine tatsächlichen Daten. Der Name nach `Host` ist der Alias, der im Launcher erscheint. Port und Schlüsseldatei sind nur nötig, wenn dein Zugang sie erfordert; entferne dann das `#`. Speichere die Datei und teste den Zugang zunächst im Terminal mit `ssh mein-server`.

Der Launcher liest die Datei bei jedem Start neu: Hinzugefügte Aliase erscheinen, entfernte verschwinden. Er unterstützt mehrere Namen in einer `Host`-Zeile und eingebundene `Include`-Dateien. Muster wie `Host *` und Ausschlüsse wie `!server` erzeugen keine Kachel. Bei bedingten `Include`-Dateien innerhalb von `Host`- oder `Match`-Blöcken kann die angezeigte Liste von den angewendeten SSH-Regeln abweichen; SSH selbst entscheidet über die Verbindung. Die SSH-Datei wird nicht verändert.

## Geräte und Optionen anpassen

Beim ersten Start wird die Datei `%LOCALAPPDATA%\HomelabLauncher\devices.json` mit Voreinstellungen angelegt. Sie enthält Anzeigenamen und Aktionen, aber keine Verbindungsdaten. Öffne sie zum Bearbeiten so:

```powershell
notepad "$env:LOCALAPPDATA\HomelabLauncher\devices.json"
```

Beispiel für zwei Geräte:

```json
{
  "title": "Homelab Launcher",
  "subtitle": "SSH sessions",
  "devices": [
    {
      "name": "Mein Server",
      "alias": "mein-server",
      "color": "#3B82F6",
      "apt": true,
      "actions": [
        { "label": "Systemstatus", "command": "uptime" }
      ]
    },
    {
      "name": "Mein Router",
      "alias": "mein-router",
      "color": "#22C55E",
      "apt": false,
      "actions": []
    }
  ]
}
```

- `name` ist der angezeigte Name; `alias` muss dem `Host`-Namen entsprechen.
- `color` ist die Tabfarbe in Windows Terminal im Format `#RRGGBB`.
- `apt: true` zeigt den Button **APT update**. Bei `false` oder fehlendem Feld wird er ausgeblendet. Aktiviere ihn nur für passende Debian-/Ubuntu-Systeme.
- `actions` enthält weitere Schaltflächen. `label` ist die Beschriftung, `command` der auf dem Gerät auszuführende Befehl. Eine leere oder fehlende Liste zeigt keine Zusatzaktionen.

Speichere gültiges JSON und starte den Launcher neu. Ein neuer SSH-Alias ohne eigenen JSON-Eintrag erhält zunächst nur den SSH-Button. Ergänze einen Eintrag, um Namen, Farbe oder weitere Optionen festzulegen. Entfernst du nur den JSON-Eintrag, bleibt die SSH-Kachel mit Standarddarstellung sichtbar. Soll sie verschwinden, entferne den Alias aus der SSH-Konfiguration.

Die mitgelieferten Einstellungen aktivieren APT für `vps`, `debian`, `pizero2` und `orangepi`; Pi-hole-Version, HA-Core-Logs und OpenWRT-Logs sind zusätzliche Aktionen.

**APT update** führt `sudo apt update && apt list --upgradable` aus und öffnet danach eine interaktive Shell auf dem Gerät. Wenn nötig, fragt das Terminal nach dem sudo-Passwort. Andere Zusatzaktionen zeigen ihre Ausgabe im Terminal; danach bleibt der lokale Terminal-Tab offen. Trage unter `actions` nur Befehle ein, deren Wirkung du kennst, und niemals Passwörter oder Schlüssel.

## Fehlerbehebung

- **Keine Kacheln:** Prüfe, ob `%USERPROFILE%\.ssh\config` konkrete `Host`-Einträge enthält, und starte den Launcher neu.
- **Verbindung klappt nicht:** Teste `ssh mein-server` direkt im Terminal. Prüfe Netzwerk, Adresse, Benutzername und gegebenenfalls Port oder Schlüssel.
- **APT-Button fehlt:** Prüfe Alias und `"apt": true` in `devices.json`; starte den Launcher neu. Nicht jedes System verwendet APT.
- **JSON-Fehler beim Start:** Prüfe Kommas, Anführungszeichen und Klammern. Lege vor Änderungen am besten eine Kopie der Datei an.

## Aus dem Quellcode bauen

Führe `Build.ps1` mit Windows PowerShell 5.1 aus. Das Ergebnis liegt unter `dist\HomelabLauncher.exe`. Die EXE enthält den Launcher und die anfänglichen Geräteeinstellungen.
