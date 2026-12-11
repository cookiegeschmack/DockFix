#!/bin/zsh
# Baut DockFix.app aus dem Quellcode und installiert sie nach /Applications.
# Für Freunde ohne Entwicklerwerkzeuge: stattdessen DockFix.dmg aus dem neuesten Release nehmen.
set -euo pipefail

cd "$(dirname "$0")"
APP="/Applications/DockFix.app"

./scripts/build_mac_app.sh

# Laufende DockFix-App beenden, bevor sie ersetzt wird
pkill -x DockFix 2>/dev/null && sleep 1 || true

# Ältere Version 0.x (Terminal-Programm als launchd-Dienst) entfernen
launchctl bootout "gui/$(id -u)/local.dockfix" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/local.dockfix.plist"

rm -rf "$APP"
ditto DockFix.app "$APP"
rm -rf DockFix.app

# Terminal-Befehl „dockfix“ zeigt auf die App
mkdir -p "$HOME/.local/bin"
ln -sf "$APP/Contents/MacOS/DockFix" "$HOME/.local/bin/dockfix"

open "$APP"
echo "✅ DockFix ist installiert und läuft in der Menüleiste."
echo "   Beim ersten Start trägt DockFix sich als Anmeldeobjekt ein (abschaltbar im Menü)."
echo "   Terminal-Befehle: ~/.local/bin/dockfix help"
