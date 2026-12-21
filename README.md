<p align="center"><img src="app/img/icon-128.png" alt="DockFix" width="96" height="96"></p>

# DockFix

Kleine Menüleisten-App für macOS, die **externe Monitore an einem Dock stabil hält**, gedacht für Thunderbolt- und USB-C-Docks mit zwei Monitoren.

Typisches Problem: Mit einem Monitor am Dock läuft alles. Mit zwei Monitoren fällt manchmal einer aus, wird schwarz oder findet nach dem Zuklappen des MacBooks kein Signal mehr. Mögliche Ursachen sind ein überlastetes Dock, HDMI-Adapter, die sich nach einer Umstellung nicht neu verbinden, oder Bildwiederholraten, die macOS zwar anbietet, die der Monitor aber gar nicht anzeigen kann. Wie macOS das Signal überträgt, kann keine App ändern. DockFix setzt rundherum an: Es senkt die Last, erkennt Aussetzer, verbindet neu und merkt sich deine Monitoreinstellungen.

---

## 📥 Download & Installation

👉 **[DockFix.dmg herunterladen (neueste Version)](https://github.com/cookiegeschmack/DockFix/releases/latest/download/DockFix.dmg)**

1. `DockFix.dmg` öffnen und **DockFix** in den Ordner **Programme** ziehen.
2. **Erster Start:** DockFix ist eine kleine private App ohne Apple-Entwicklerzertifikat. macOS fragt deshalb beim ersten Öffnen einmal nach:
   - **macOS 15 und neuer:** DockFix einmal öffnen und die Meldung schließen. Dann *Systemeinstellungen → Datenschutz & Sicherheit* öffnen, ganz nach unten scrollen und bei DockFix auf **„Dennoch öffnen“** klicken.
   - **macOS 13 und 14:** Im Programme-Ordner Rechtsklick auf DockFix → **„Öffnen“** → **„Öffnen“**.

   Die DMG enthält dazu auch die Anleitung „Erster Start – bitte lesen.txt“.
3. DockFix erscheint als **Monitor-Symbol in der Menüleiste** (oben rechts) und startet ab dann automatisch bei jeder Anmeldung.

**Voraussetzungen:** macOS 13 Ventura oder neuer, Mac mit Apple-Chip oder Intel.

**Updates:** DockFix sucht selbst nach neuen Versionen. Ein Klick installiert sie, deine Einstellungen bleiben erhalten.

---

## 🚀 Erste Schritte

1. **Dock mit den Monitoren anschließen.** Im Menü des Symbols in der Menüleiste siehst du, wie viele Monitore erkannt werden und wie viele Daten sie ungefähr brauchen.
2. **Auflösung und Hz einstellen:** Menüleiste → **„Status & Einstellungen …“**. Dort hat jeder Monitor eine Auswahl mit allen Modi. Die Hz-Zahl lässt sich auch direkt im Menü des Monitors ändern.
3. **Als Profil speichern:** Im gleichen Fenster unter „Profile“ einen Namen eingeben (z. B. „Schreibtisch“) und speichern. DockFix stellt diese Einstellung ab jetzt automatisch wieder her, nach dem Einstecken, Zuklappen und Aufwachen.
4. **Ein Monitor bleibt schwarz?**
   - Bei einer bestimmten Hz-Zahl: **„Bleibt schwarz? Modus sperren“**. DockFix schaltet zurück und nutzt diesen Modus nie wieder.
   - Nach dem Zuklappen: Beim Monitor **„Nach dem Zuklappen Signal neu aufbauen“** ankreuzen.
   - Zwischendurch: Menüleiste → **„Bildschirme neu verbinden“** oder beim Monitor **„Signal jetzt neu aufbauen“**. Der Mac bleibt dabei entsperrt.
5. **Nur einen Monitor nutzen:** Im Fenster den **An/Aus-Schalter** neben dem Monitor umlegen. Im Menü geht es über **„Eingeschaltet“** im Untermenü des Monitors. Ein abgeschalteter Monitor steht im Menü als **„… – aus“**, ein Klick schaltet ihn wieder ein.

Was DockFix alles macht, erklärt auch der **ⓘ-Button** oben rechts im Fenster.

---

## ✨ Funktionen

| Funktion | Was passiert |
|---|---|
| **Sparmodus** | Sobald zwei externe Monitore dranhängen, wird die Bildwiederholrate auf 60 Hz begrenzt, auf Wunsch auch die Auflösung. Das senkt die Datenmenge durchs Dock. Die Ansichtsgröße („sieht aus wie …“) bleibt möglichst gleich. Für Monitore in einem Profil gilt der Sparmodus nicht. |
| **Profile** | Merken sich Auflösung, Hz, Anordnung und Hauptbildschirm deiner externen Monitore und auf Wunsch Tonausgabe und Mikrofon. DockFix stellt sie automatisch wieder her: nach dem Einstecken, Zuklappen, Aufwachen und Neu-Verbinden. Was du in DockFix änderst, landet automatisch im aktiven Profil. Steht der Ton auf „unverändert“, fasst DockFix ihn nicht an. |
| **Anordnung** | Zeigt alle Bildschirme als Kacheln. Ziehen verschiebt sie, sie rasten am Nachbarn ein. „Als Hauptbildschirm“ oder ein Doppelklick legt fest, wo Menüleiste und Dock sind. |
| **Sicherheitsfrage** | Nach jeder Änderung in DockFix (Profil anwenden, Auflösung, Hz, Anordnung, Hauptbildschirm) fragt ein kleines Fenster 30 Sekunden lang „Neue Einstellung behalten?“. Ohne „Behalten“ stellt DockFix Modi, Anordnung, Ton und Profil wie vorher wieder her. Esc setzt sofort zurück, Return behält. Abschaltbar. |
| **Neu verbinden** | Jeder externe Monitor wird kurz auf eine andere Hz-Zahl gestellt und wieder zurück. Er baut das Signal dabei komplett neu auf. Die Bildschirme gehen dafür nicht aus, der Mac bleibt also entsperrt. |
| **Watchdog** | Fällt ein Monitor weg, während der andere noch läuft, verbindet DockFix neu. Nach höchstens 3 Versuchen gibt DockFix auf, damit es nicht in einer Schleife hängt. |
| **Zuklappen** | Klappst du das MacBook zu, stellt macOS alle Monitore neu ein. DockFix verbindet danach einmal neu (abschaltbar). |
| **Monitore abschalten** | Schaltet einen externen Monitor ab, ohne Kabel zu ziehen, z. B. wenn du nur einen Bildschirm brauchst. DockFix merkt sich das und schaltet ihn auch nach dem Neu-Einstecken wieder ab, bis du ihn einschaltest. Ein Bildschirm bleibt immer an. Beendest du DockFix, gehen alle abgeschalteten Monitore wieder an. |
| **Signal neu aufbauen** | Für einzelne Monitore einschaltbar: Nach dem Zuklappen stellt DockFix den Monitor kurz auf eine andere Hz-Zahl und zurück. Das wirkt stärker als Aus- und Einschalten und hilft, wenn ein Monitor „kein Signal“ zeigt, obwohl macOS ihn als verbunden führt. Lässt sich auch jederzeit von Hand auslösen. |
| **Modi sperren** | Manche Monitore bleiben bei bestimmten Modi schwarz, obwohl macOS sie anbietet (z. B. eine Hz-Zahl über einen HDMI-Adapter). Gesperrte Modi nutzt DockFix nie. Stellt macOS so einen Modus von sich aus ein, etwa beim Zuklappen, schaltet DockFix sofort weg. |
| **Menüleiste** | Zeigt den Status, bei einem Aussetzer ein ⚠︎. Pro Monitor gibt es ein Untermenü mit Hz-Auswahl, Neuaufbau, Sperren und An/Aus, dazu Profile, „Bildschirme neu verbinden“, „Protokoll öffnen“ und „Beim Anmelden starten“. |
| **Protokoll** | Ein- und Ausstecken, Zu- und Aufklappen, Aufwachen und jeden Aussetzer notiert DockFix mit Uhrzeit in `~/Library/Logs/DockFix.log`. So lässt sich nachvollziehen, wann ein Monitor ausfällt. |

### Tipps bei Problemen

- **Am stabilsten** laufen Monitore ohne Umwandlung: DisplayPort-Ausgang → DisplayPort-Eingang bzw. USB-C → DisplayPort. HDMI-Adapter und USB-C-zu-HDMI-Kabel verlieren bei jeder Umstellung (Zuklappen, Aufwachen) leichter das Signal.
- **Hohe Hz-Zahlen über HDMI** (z. B. 144 Hz bei 2560 × 1440) liegen nah an der Grenze von HDMI 2.0. Bleibt der Monitor ab und zu schwarz, probier eine Stufe weniger (z. B. 120 Hz).
- Im **Menü des Monitors** helfen oft: automatische Eingangssuche aus, Tiefschlaf bzw. Energiesparmodus aus, FreeSync/Adaptive-Sync aus (macOS nutzt das über HDMI ohnehin nicht).
- In macOS für den betroffenen Monitor **HDR ausschalten** (Systemeinstellungen → Displays). HDR braucht mehr Bandbreite.
- Eine aktuelle **Firmware für das Dock** gibt es beim Hersteller des Docks.

### Einstellungen

Alles lässt sich im Statusfenster ändern. Gespeichert wird in `~/.config/dockfix/config.json`:

| Schlüssel | Standard | Bedeutung |
|---|---|---|
| `maxRefreshHz` | `60` | höchste Bildwiederholrate im Sparmodus |
| `maxResolution` | `""` | höchste Signal-Auflösung, z. B. `"2560x1440"`; leer heißt keine Grenze |
| `minExternalDisplays` | `2` | ab wie vielen externen Monitoren der Sparmodus greift |
| `autoRecover` | `true` | bei Aussetzern automatisch neu verbinden |
| `recoverCooldownSeconds` | `45` | Mindestabstand zwischen zwei Reparaturversuchen |
| `maxRecoverAttempts` | `3` | so viele Versuche, dann gibt DockFix auf |
| `resyncAfterLidClose` | `true` | nach dem Zuklappen einmal neu verbinden |
| `lidResyncDelaySeconds` | `4` | so lange nach dem Zuklappen warten |
| `blockedModes` | `{}` | gesperrte Modi je Monitor |
| `signalRebuildDisplays` | `[]` | Monitore, deren Signal nach dem Zuklappen neu aufgebaut wird |
| `disabledDisplays` | `[]` | abgeschaltete Monitore |
| `confirmSeconds` | `30` | so lange fragt DockFix nach Änderungen nach; `0` = nicht nachfragen |
| `allowDisplaySleep` | `false` | als letzten Ausweg die Bildschirme aus- und wieder einschalten; sperrt den Mac, wenn er nach dem Ausschalten ein Passwort verlangt |

Profile stehen in `~/.config/dockfix/profiles.json`. Monitore erkennt DockFix an Hersteller-, Modell- und Seriennummer, auch nach einem Kabelwechsel. Passen mehrere Profile, gilt das zuletzt gewählte. Änderungen in den Systemeinstellungen übernimmt DockFix nicht ins Profil. Ändere Auflösung und Hz deshalb am besten direkt in DockFix.

### Gut zu wissen

- DockFix stellt Modi so ein, dass macOS sie sich merkt. Zurückstellen geht jederzeit unter Systemeinstellungen → Displays.
- Steckst du absichtlich einen von zwei Monitoren ab, hält DockFix das zunächst für einen Aussetzer und schaltet die Bildschirme bis zu dreimal kurz aus und an. Danach akzeptiert es den neuen Zustand.
- Die angezeigte Datenrate ist eine Schätzung (8 Bit RGB plus etwa 10 % Austastlücke). Sie eignet sich zum Vergleichen, nicht als Messwert.
- **Datenschutz:** DockFix arbeitet komplett lokal. Ins Internet geht es nur für die Update-Suche, und zwar zu GitHub.
- **Deinstallieren:** DockFix im Menü beenden, unter Systemeinstellungen → Allgemein → Anmeldeobjekte entfernen und die App in den Papierkorb legen. Einstellungen liegen in `~/.config/dockfix/`.

DockFix ist ein privates Hobbyprojekt. Nutzung auf eigene Gefahr, ohne Gewähr.

---

## 🛠️ Für Entwickler

### Aus dem Quellcode bauen

```bash
./install.sh      # baut DockFix.app, installiert nach /Applications, legt ~/.local/bin/dockfix an
./uninstall.sh    # entfernt App, Anmeldeobjekt und Terminal-Befehl
```

Gebaut wird ohne Xcode-Projekt, nur mit den Command Line Tools (`swiftc`): `./scripts/build_mac_app.sh` erzeugt ein Universal Binary und signiert es ad hoc.

### Terminal-Befehle

Dieselbe App funktioniert auch als Terminal-Befehl, über `~/.local/bin/dockfix` (nach `install.sh`) oder `/Applications/DockFix.app/Contents/MacOS/DockFix`:

```bash
dockfix list                 # Monitore, aktuelle Modi, Profile
dockfix list --modes         # alle verfügbaren Modi
dockfix apply                # Profil bzw. Sparmodus sofort anwenden
dockfix set 1 2560x1440 60   # Monitor Nr. 1 gezielt einstellen
dockfix repair               # Signal aller Monitore neu aufbauen (Mac bleibt entsperrt)
dockfix repair --sleep       # Bildschirme aus und wieder an (sperrt ggf. den Mac)
```

### Neue Version veröffentlichen

Installierte Apps prüfen das **„Latest Release“** auf GitHub. Ein Release kommt also sofort bei allen an, deshalb vorher testen.

1. Branch anlegen: `git checkout -b feature/name`
2. Umsetzen und eine Testversion bauen: `./scripts/build_mac_app.sh && open DockFix.app`. Vorher die installierte DockFix beenden.
3. Changelog in `app/js/changelog.js` ergänzen (oben unter `@@CHANGELOG_START@@`).
4. Committen, mergen und veröffentlichen:
   ```bash
   git checkout main && git merge --no-ff feature/name && git push
   ./scripts/publish_release.sh 1.4.0 "Titel der Version"
   ```

`publish_release.sh` trägt die Version in `macos/Info.plist` und `app/index.html` ein, baut App und DMG, committet und pusht die Versionsdateien. Danach erstellt es das GitHub-Release mit `DockFix.dmg` als „Latest“. Versionsnummern: neue Funktionen → 1.x.0, Fehlerbehebungen → 1.x.y.

### Aufbau

```
DockFix/
├── macos/
│   ├── main.swift            Menüleisten-App, Statusfenster (WKWebView), Profile, Update-Anbindung
│   ├── DockFixCore.swift     Monitore, Sparmodus, Profile, Watchdog, Protokoll, Terminal-Befehle
│   ├── Layout.swift          Anordnung und Hauptbildschirm
│   ├── Audio.swift           Tonausgabe und Mikrofon (CoreAudio)
│   ├── Confirm.swift         „Neue Einstellung behalten?“ mit 30-Sekunden-Countdown
│   ├── UpdateManager.swift   Update-System (GitHub Releases)
│   ├── Info.plist
│   └── AppIcon.icns          aus design/dockfix-logo.svg (design/make_icon.sh)
├── app/                      Oberfläche des Statusfensters (HTML/CSS/JS)
│   ├── js/changelog.js       „Was ist neu?“ und Release-Notizen
│   └── uf/                   Oberfläche des Update-Systems
├── scripts/                  bauen, DMG, Release
├── design/                   Logo (SVG) und Icon-Skript
├── updatefeature.config      App-Name, Repo, Quelldateien
└── install.sh / uninstall.sh
```

- **Monitore:** CoreGraphics (`CGDisplayRegisterReconfigurationCallback`, `CGDisplayCopyAllDisplayModes`, `CGConfigureDisplayWithDisplayMode`)
- **Neu verbinden:** Signal-Neuaufbau über einen kurzen Moduswechsel; als letzter Ausweg (abschaltbar) `pmset displaysleepnow`, danach `caffeinate -u`
- **Anordnung:** `CGConfigureDisplayOrigin`; Hauptbildschirm ist der Bildschirm bei (0, 0)
- **Ton:** CoreAudio (`kAudioHardwarePropertyDefaultOutputDevice` / `…InputDevice`), Geräte über ihre UID
- **Abschalten:** `CGSConfigureDisplayEnabled` (nicht dokumentierte CoreGraphics-Funktion, wird zur Laufzeit gesucht), gilt bis zur Abmeldung
- **Zuklappen:** `AppleClamshellState` aus `IOPMrootDomain`
- **Autostart:** `SMAppService.mainApp` (Anmeldeobjekt, ab macOS 13)
