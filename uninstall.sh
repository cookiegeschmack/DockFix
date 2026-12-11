#!/bin/zsh
# Entfernt DockFix (App, Anmeldeobjekt, Terminal-Befehl). Einstellungen und Protokoll bleiben erhalten.
set -u

APP="/Applications/DockFix.app"

# Anmeldeobjekt austragen, solange die App noch da ist
if [ -x "$APP/Contents/MacOS/DockFix" ]; then
  "$APP/Contents/MacOS/DockFix" --unregister-login-item 2>/dev/null || true
fi
pkill -x DockFix 2>/dev/null || true

# Auch die alte Version 0.x (launchd-Dienst) entfernen, falls noch vorhanden
launchctl bootout "gui/$(id -u)/local.dockfix" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/local.dockfix.plist"

rm -rf "$APP"
rm -f "$HOME/.local/bin/dockfix"

echo "DockFix wurde entfernt."
echo "Übrig bleiben: ~/.config/dockfix/, ~/Library/Logs/DockFix.log und ~/Library/Application Support/DockFix/."
echo "Falls DockFix noch unter Systemeinstellungen → Allgemein → Anmeldeobjekte steht, dort entfernen."
echo "Die eingestellten Bildwiederholraten bleiben gespeichert; ändern unter Systemeinstellungen → Displays."
