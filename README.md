# DockFix

Kleine Menüleisten-App für macOS, die **zwei externe Monitore an einem Thunderbolt-Dock** (z. B. HP Thunderbolt Dock G2) stabil hält.

Mit nur einem Monitor am Dock läuft alles. Mit zwei Monitoren fällt manchmal einer aus oder wird schwarz. Meist ist das Dock überlastet, weil sich beide Bildsignale und alle USB-Geräte die eine Thunderbolt-3-Leitung zum Mac teilen. Wie das Signal übertragen wird, regelt der Grafiktreiber von macOS, und daran kann keine App etwas ändern. DockFix setzt deshalb an drei anderen Stellen an.

---

## 📥 Download & Installation

> **Das Repository ist privat.** Download und automatische Updates funktionieren nur auf Macs, auf denen die
> [GitHub CLI](https://cli.github.com) mit einem Konto mit Zugriff angemeldet ist (`gh auth login`).
> Für andere Macs: die DMG per AirDrop weitergeben. Automatische Updates bekommen sie erst, wenn das Repo öffentlich wird.

```bash
gh release download --repo cookiegeschmack/DockFix -p DockFix.dmg
```

1. `DockFix.dmg` öffnen und **DockFix** in **Programme** ziehen.
2. Erster Start: Die App ist ad-hoc signiert, also ohne Apple-Entwicklerzertifikat.
   - macOS 15 und neuer: einmal öffnen, dann *Systemeinstellungen → Datenschutz & Sicherheit → „Dennoch öffnen“*.
   - macOS 13–14: Rechtsklick → „Öffnen“.

   Die DMG enthält dazu die Datei „Erster Start – bitte lesen.txt“.
3. DockFix erscheint als Symbol in der Menüleiste und trägt sich beim ersten Start als Anmeldeobjekt ein.

Voraussetzung: macOS 13 Ventura oder neuer.

*Aus dem Quellcode:* `./install.sh` baut die App, kopiert sie nach `/Applications` und startet sie. Entfernen geht mit `./uninstall.sh`.

---

## ✨ Funktionen

| Funktion | Was passiert |
|---|---|
| **Sparmodus** | Sobald zwei externe Monitore dranhängen, wird die Bildwiederholrate auf 60 Hz begrenzt. Auf Wunsch wird auch die Auflösung begrenzt. Das senkt die Datenmenge durchs Dock. Die Ansichtsgröße („sieht aus wie …“) bleibt möglichst gleich. |
| **Watchdog** | Fällt ein Monitor weg, während der andere noch läuft, schaltet DockFix die Bildschirme kurz aus und wieder an. Mac und Dock bauen die Verbindung dabei neu auf. Nach höchstens 3 Versuchen gibt DockFix auf, damit es nicht in einer Schleife hängt. |
| **Profile** | Ein Profil merkt sich Auflösung und Hz deiner externen Monitore und stellt sie automatisch wieder her: nach dem Einstecken, Zuklappen, Aufwachen und Neu-Verbinden. Auflösung und Hz wählst du direkt im Statusfenster, die Hz-Zahl auch in der Menüleiste. Ist ein Profil aktiv, wird es dabei automatisch angepasst. Für Monitore im Profil gilt der Sparmodus nicht. |
| **Zuklappen** | Klappst du den Laptop zu, stellt macOS alle Monitore neu ein. Monitore hinter HDMI-Adaptern finden danach oft kein Signal mehr, obwohl macOS sie noch als verbunden führt. DockFix wartet deshalb nach dem Zuklappen ein paar Sekunden und verbindet die Bildschirme dann einmal neu. Abschaltbar im Statusfenster. |
| **Modi sperren** | Manche Monitore bleiben bei bestimmten Modi schwarz, obwohl macOS sie anbietet (z. B. 100 Hz über einen HDMI-Adapter). Mit „Bleibt schwarz? Modus sperren“ (Fenster oder Menüleiste → Monitor) sperrst du den aktuellen Modus. DockFix schaltet dann auf den vorherigen zurück, nutzt den gesperrten Modus nie wieder und schaltet sofort weg, falls macOS ihn von sich aus einstellt, etwa beim Zuklappen. Entsperren geht im Fenster. |
| **Signal neu aufbauen** | Für einzelne Monitore einschaltbar (Fenster oder Menüleiste → Monitor). Nach dem Zuklappen stellt DockFix den Monitor kurz auf eine andere Hz-Zahl und wieder zurück. Dabei muss der Monitor das Bildsignal komplett neu aufbauen, das wirkt stärker als Aus- und Einschalten. Gedacht für Monitore, die nach dem Zuklappen „kein Signal“ zeigen, obwohl macOS sie als verbunden führt. Auch jederzeit von Hand auslösbar. |
| **Protokoll** | Jedes Ein- und Ausstecken, jedes Zu- und Aufklappen, jedes Aufwachen und jeder Aussetzer wird mit Uhrzeit und geschätzter Datenrate notiert, in `~/Library/Logs/DockFix.log`. |
| **Menüleiste** | Zeigt den Status an, z. B. „2 externe Monitore · ca. 26 Gbit/s“. Bei einem Aussetzer erscheint ein ⚠︎. Dazu gibt es „Bildschirme neu verbinden“, „Sparmodus anwenden“, „Protokoll öffnen“ und „Beim Anmelden starten“. |
| **Statusfenster** | Zeigt Monitore mit Auflösung, Hz und Datenrate, die Sparmodus-Einstellungen zum Anklicken und die letzten Protokollzeilen. |
| **Updates** | DockFix sucht automatisch nach neuen Versionen auf GitHub. Ein Klick lädt das Update, ersetzt die App und startet sie neu. Danach zeigt „Was ist neu?“ die Neuerungen. Grundlage ist das [UpdateFeature](https://github.com/cookiegeschmack/Updatefeature). |

**Tipp:** Wird ein Monitor schwarz, bleibt aber in macOS angemeldet, kann der Watchdog das nicht erkennen. Dann hilft „Bildschirme neu verbinden“ im Menü (⌘R, solange das Menü offen ist). Für ein globales Tastenkürzel kannst du in der App „Kurzbefehle“ die Aktion „Shell-Skript ausführen“ mit `~/.local/bin/dockfix repair` anlegen.

### Einstellungen

Die Einstellungen lassen sich im Statusfenster ändern. Sie stehen in `~/.config/dockfix/config.json`:

| Schlüssel | Standard | Bedeutung |
|---|---|---|
| `maxRefreshHz` | `60` | höchste Bildwiederholrate; reicht 60 nicht, versuch es mit 50 |
| `maxResolution` | `""` | höchste Signal-Auflösung, z. B. `"2560x1440"`; leer heißt keine Grenze |
| `minExternalDisplays` | `2` | ab wie vielen externen Monitoren der Sparmodus greift |
| `autoRecover` | `true` | bei Aussetzern automatisch neu verbinden |
| `recoverCooldownSeconds` | `45` | Mindestabstand zwischen zwei Reparaturversuchen |
| `maxRecoverAttempts` | `3` | so viele Versuche, dann gibt DockFix auf |
| `resyncAfterLidClose` | `true` | nach dem Zuklappen einmal neu verbinden |
| `lidResyncDelaySeconds` | `4` | so lange nach dem Zuklappen warten, bevor neu verbunden wird |
| `blockedModes` | `{}` | gesperrte Modi je Monitor; am einfachsten im Fenster sperren und entsperren |
| `signalRebuildDisplays` | `[]` | Monitore (Kennungen), deren Signal nach dem Zuklappen neu aufgebaut wird; am einfachsten im Fenster ankreuzen |

### Profile

Gespeichert in `~/.config/dockfix/profiles.json`. Monitore werden an Hersteller-, Modell- und Seriennummer erkannt. Das funktioniert auch nach einem Kabelwechsel.

- **Speichern:** Auflösung und Hz einstellen, dann im Statusfenster „Aktuelle Einstellung als Profil speichern“ oder Menü → Profil → „… speichern“.
- **Automatisch:** Ist der Haken gesetzt, stellt DockFix das Profil wieder her, sobald alle seine Monitore verbunden sind. Passen mehrere Profile, gilt das zuletzt gewählte.
- **Ändern:** Wählst du in DockFix eine andere Auflösung oder Hz-Zahl, übernimmt DockFix sie ins aktive Profil. Änderungen in den Systemeinstellungen übernimmt DockFix nicht, es stellt beim nächsten Ereignis wieder das Profil her.
- Fehlt ein Modus, zum Beispiel wegen eines anderen Kabels, nimmt DockFix dieselbe Auflösung mit der nächstniedrigeren Hz-Zahl.

### Terminal-Befehle

`install.sh` legt den Befehl `~/.local/bin/dockfix` an. Er zeigt auf die App:

```bash
dockfix list            # Monitore, aktuelle Modi und geschätzte Datenrate
dockfix list --modes    # alle verfügbaren Modi
dockfix apply           # Sparmodus sofort anwenden
dockfix set 1 2560x1440 60   # Monitor Nr. 1 gezielt einstellen
dockfix repair          # Bildschirme aus und wieder an
```

### Gut zu wissen

- macOS merkt sich die eingestellte Bildwiederholrate pro Monitor. Das ist so gewollt: Beim nächsten Einstecken startet der Monitor gleich im sparsamen Modus. Zurückstellen geht unter Systemeinstellungen → Displays.
- Steckst du absichtlich nur einen der beiden Monitore ab, hält DockFix das zunächst für einen Aussetzer. Die Bildschirme gehen dann bis zu dreimal kurz aus und wieder an, danach akzeptiert DockFix den neuen Zustand.
- Die Datenrate ist eine Schätzung (8 Bit RGB plus etwa 10 % Austastlücke). Sie eignet sich zum Vergleichen, nicht als exakter Messwert.
- Am stabilsten laufen Monitore ohne Umwandlung: DisplayPort-Ausgang → DisplayPort-Eingang bzw. USB-C → DisplayPort. HDMI-Adapter und USB-C-zu-HDMI-Kabel verlieren bei jeder Umstellung (Zuklappen, Aufwachen) leichter das Signal.
- Bringt der Sparmodus nichts, liegt es wahrscheinlich nicht an der Datenmenge. Dann helfen eher eine aktuelle Dock-Firmware (das HP-Update läuft nur unter Windows) oder andere Kabel.

---

## 🚀 Neue Version veröffentlichen

Der Ablauf ist derselbe wie bei EasyKitchen (Details: [Updatefeature – Release-Prozess](https://github.com/cookiegeschmack/Updatefeature/blob/main/docs/03-release-prozess.md)). Installierte Apps prüfen immer das **„Latest Release“** auf GitHub. Ein Release ist also sofort bei allen sichtbar, deshalb vorher testen.

1. **Branch** für die Änderung anlegen:
   ```bash
   git checkout -b feature/name      # oder fix/name
   ```
2. Umsetzen und **Testversion bauen**. Sie trägt noch die alte Versionsnummer, das ist gewollt:
   ```bash
   ./scripts/build_mac_app.sh && open DockFix.app
   ```
   Vorher die installierte DockFix im Menü beenden, sonst laufen zwei Watchdogs gleichzeitig.
3. **Changelog** in `app/js/changelog.js` ergänzen: oben unter `@@CHANGELOG_START@@` einen Eintrag mit `version`, `title` und `items`. Fehlt der Eintrag, legt das Release-Skript ihn aus der Beschreibung an.
4. Auf dem Branch committen.
5. **Mergen und veröffentlichen:**
   ```bash
   git checkout main && git pull --ff-only
   git merge --no-ff feature/name -m "Merge: …"
   git push origin main
   ./scripts/publish_release.sh 1.1.0 "Titel der Version"
   git branch -d feature/name && git push origin --delete feature/name
   ```

`publish_release.sh` trägt die Version in `macos/Info.plist` und `app/index.html` ein, baut App und DMG, committet und pusht die Versionsdateien. Danach erstellt es das GitHub-Release mit `DockFix.dmg` als „Latest“. Ohne Versionsnummer zählt es die letzte Stelle hoch (1.0.3 → 1.0.4). Mehrere Punkte in der Beschreibung trennst du mit `;`.

**Versionsnummern:** neue Funktionen → MINOR (1.0.x → 1.1.0), Fehlerbehebungen → PATCH (1.1.0 → 1.1.1).

---

## 🛠️ Technik

```
DockFix/
├── macos/
│   ├── main.swift            Menüleisten-App, Statusfenster (WKWebView), Bridge, UpdateFeature-Anbindung („// UF:“)
│   ├── DockFixCore.swift     Monitore, Sparmodus, Watchdog, Protokoll, Terminal-Befehle
│   ├── UpdateManager.swift   aus dem UpdateFeature (nicht ändern, nur neu kopieren)
│   ├── Info.plist
│   └── AppIcon.icns          aus design/dockfix-logo.svg (design/make_icon.sh)
├── app/                      Oberfläche des Statusfensters
│   ├── index.html, css/app.css, js/app.js
│   ├── js/changelog.js       „Was ist neu?“ und Release-Notizen
│   └── uf/                   aus dem UpdateFeature (updatefeature.js/.css, whatsnew.js)
├── scripts/                  aus dem UpdateFeature (bauen, DMG, Release)
├── design/                   Logo (SVG) und Icon-Skript
├── updatefeature.config      App-Name, Repo, Quelldateien
├── install.sh / uninstall.sh
└── README.md
```

- **Monitore:** CoreGraphics (`CGDisplayRegisterReconfigurationCallback`, `CGDisplayCopyAllDisplayModes`, `CGConfigureDisplayWithDisplayMode`)
- **Neu verbinden:** `pmset displaysleepnow`, danach `caffeinate -u`
- **Autostart:** `SMAppService.mainApp` (Anmeldeobjekt, ab macOS 13)
- **Updates:** [UpdateFeature](https://github.com/cookiegeschmack/Updatefeature) (Stand `859dbbe`). Bei Änderungen am UpdateFeature `macos/UpdateManager.swift`, `app/uf/` und `scripts/` von dort neu kopieren.
- Baut ohne Xcode-Projekt: `./scripts/build_mac_app.sh` (Universal Binary, ad-hoc signiert)
