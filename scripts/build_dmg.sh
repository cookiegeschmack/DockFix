#!/bin/bash
# Erstellt <APP_NAME>.dmg mit klarem Installationsfenster:
#   App links → Pfeil → „Applications“ rechts, Hintergrund mit Anleitung (DE/EN), Anleitungsdatei.
# Lehre aus EasyKitchen: Ohne Layout starten viele die App direkt aus dem DMG-Fenster
# (läuft dann „wie von einer externen Festplatte“, Updates schlagen fehl).
set -e
source "$(dirname "$0")/_config.sh"

bash "$UF_SCRIPTS/build_mac_app.sh"

echo "▶︎ Erstelle $APP_NAME.dmg …"
TEMP="$ROOT/.dmg_temp"
rm -rf "$TEMP" "$DMG"
mkdir -p "$TEMP/.background"
cp -R "$APP" "$TEMP/"
ln -s /Applications "$TEMP/Applications"
MIN_MACOS=$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" "$INFO_PLIST" 2>/dev/null || echo "11.0")
README="Erster Start – bitte lesen.txt"
cat > "$TEMP/$README" <<TXT
$APP_NAME – Installation & erster Start
=========================================

1. „$APP_NAME“ auf den Ordner „Applications“ (Programme) ziehen.
   Wurde $APP_NAME doch direkt aus diesem Fenster gestartet, bietet die App an,
   sich selbst in den Programme-Ordner zu verschieben.

2. $APP_NAME ist eine private App ohne Apple-Entwicklerzertifikat.
   macOS fragt deshalb beim allerersten Öffnen nach:

   macOS 15 (Sequoia) und neuer:
   • $APP_NAME einmal öffnen → Meldung mit „Fertig“ schließen
   • Systemeinstellungen → Datenschutz & Sicherheit → ganz nach unten
   • Bei „$APP_NAME wurde blockiert …“ auf „Dennoch öffnen“ klicken

   macOS 11 bis 14:
   • Im Programme-Ordner Rechtsklick (oder Ctrl-Klick) auf $APP_NAME → „Öffnen“ → „Öffnen“

3. Falls „$APP_NAME ist beschädigt“ erscheint: Terminal öffnen und eingeben
     xattr -cr /Applications/$APP_NAME.app

Voraussetzungen: macOS $MIN_MACOS oder neuer.
TXT

# Hintergrund (1x + 2x Retina)
BG1="$TEMP/.bg1.png"; BG2="$TEMP/.bg2.png"
if swift "$UF_SCRIPTS/dmg_background.swift" "$BG1" 1 "${DMG_TITLE_DE:-$APP_NAME installieren}" "${DMG_HINT_DE:-Ziehe $APP_NAME auf den Ordner „Applications“}" "${DMG_HINT_EN:-Drag $APP_NAME onto the “Applications” folder}" >/dev/null 2>&1 &&
   swift "$UF_SCRIPTS/dmg_background.swift" "$BG2" 2 "${DMG_TITLE_DE:-$APP_NAME installieren}" "${DMG_HINT_DE:-Ziehe $APP_NAME auf den Ordner „Applications“}" "${DMG_HINT_EN:-Drag $APP_NAME onto the “Applications” folder}" >/dev/null 2>&1; then
  tiffutil -cathidpicheck "$BG1" "$BG2" -out "$TEMP/.background/background.tiff" >/dev/null 2>&1 || cp "$BG1" "$TEMP/.background/background.tiff"
fi
rm -f "$BG1" "$BG2"

# Beschreibbares Image → Fensterlayout per Finder (AppleScript) → komprimieren
RW="$ROOT/.${APP_NAME}_rw.dmg"
VOL="$APP_NAME"
rm -f "$RW"
[ -d "/Volumes/$VOL" ] && hdiutil detach "/Volumes/$VOL" -force -quiet || true
hdiutil create -volname "$VOL" -srcfolder "$TEMP" -fs HFS+ -format UDRW -ov "$RW" >/dev/null
DEV=$(hdiutil attach "$RW" -readwrite -noverify -noautoopen | awk '/Apple_HFS/ {print $1; exit}')
sleep 1
BGLINE=''
[ -f "/Volumes/$VOL/.background/background.tiff" ] && BGLINE='set background picture of opts to file ".background:background.tiff"'
if osascript <<OSA >/dev/null 2>&1
tell application "Finder"
  tell disk "$VOL"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    try
      set pathbar visible of container window to false
    end try
    set the bounds of container window to {200, 120, 840, 548}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 96
    set text size of opts to 13
    $BGLINE
    set position of item "$APP_NAME.app" of container window to {170, 190}
    set position of item "Applications" of container window to {470, 190}
    set position of item "$README" of container window to {320, 318}
    update without registering applications
    delay 1
    close
  end tell
end tell
OSA
then
  echo "  ✓ Fensterlayout gesetzt ($APP_NAME → Applications)"
else
  echo "  ⚠︎ Fensterlayout nicht gesetzt (Finder-Automation erlauben: Systemeinstellungen → Datenschutz → Automation) – DMG funktioniert trotzdem"
fi
chmod -Rf go-w "/Volumes/$VOL" 2>/dev/null || true
sync
hdiutil detach "$DEV" -quiet || hdiutil detach "/Volumes/$VOL" -force -quiet
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$DMG" >/dev/null
rm -f "$RW"
rm -rf "$TEMP"
echo "✅ Fertig: $DMG"
