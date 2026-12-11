#!/bin/bash
# Gemeinsame Hilfe: Projekt-Hauptverzeichnis finden und updatefeature.config laden.
# Gesucht wird (in dieser Reihenfolge): $UF_ROOT, aktuelles Verzeichnis, Ordner des Skripts, dessen Elternordner.

uf_find_root() {
  local here; here="$(cd "$(dirname "${BASH_SOURCE[1]}")" && pwd)"
  for d in "${UF_ROOT:-}" "$(pwd)" "$here" "$(dirname "$here")"; do
    if [ -n "$d" ] && [ -f "$d/updatefeature.config" ]; then echo "$d"; return 0; fi
  done
  echo "❌ updatefeature.config nicht gefunden (siehe updatefeature.config.example)" >&2
  return 1
}

ROOT="$(uf_find_root)" || exit 1
# shellcheck disable=SC1091
source "$ROOT/updatefeature.config"
: "${APP_NAME:?APP_NAME fehlt in updatefeature.config}"
: "${GITHUB_REPO:?GITHUB_REPO fehlt in updatefeature.config}"
INFO_PLIST="$ROOT/${INFO_PLIST:-macos/Info.plist}"
WEB_DIR="$ROOT/${WEB_DIR:-app}"
APP="$ROOT/$APP_NAME.app"
DMG="$ROOT/$APP_NAME.dmg"
UF_SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
