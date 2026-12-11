#!/bin/zsh
# Baut macos/AppIcon.icns aus design/dockfix-logo.svg. Nur nötig, wenn sich das Logo ändert.
set -euo pipefail
cd "$(dirname "$0")/.."

TMP="$(mktemp -d)"
swift design/make_icon.swift design/dockfix-logo.svg "$TMP/AppIcon.iconset"
iconutil -c icns "$TMP/AppIcon.iconset" -o macos/AppIcon.icns
cp "$TMP/AppIcon.iconset/icon_128x128.png" app/img/icon-128.png
rm -rf "$TMP"
echo "✅ macos/AppIcon.icns und app/img/icon-128.png aktualisiert"
