#!/bin/bash
# Baut <APP_NAME>.app (Swift/Cocoa + WKWebView) – ohne Xcode-Projekt.
# Lehren aus EasyKitchen:
#   • IMMER mit fester Zielversion kompilieren (-target …-macos<Minimum>), sonst übernimmt swiftc die
#     macOS-Version des Build-Macs als Minimum → App startet auf älteren Macs nicht („minos 27“).
#   • Apple Silicon ist Pflicht; Intel wird ergänzt, wenn die Toolchain es kann (Universal Binary).
#   • Ad-hoc signieren (codesign -s -) – sonst meldet macOS „beschädigt“ auf anderen Macs.
set -e
source "$(dirname "$0")/_config.sh"

BUILD="$ROOT/.build"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$INFO_PLIST" 2>/dev/null || echo "1.0.0")
MIN_MACOS=$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" "$INFO_PLIST" 2>/dev/null || echo "11.0")
SOURCES=()
for s in ${SWIFT_SOURCES:-macos/main.swift}; do SOURCES+=("$ROOT/$s"); done

echo "▶︎ Baue $APP_NAME v$VERSION …"
rm -rf "$APP" "$BUILD"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$BUILD"

MCACHE="${TMPDIR:-/tmp}/uf-swift-module-cache"
if ! swiftc -module-cache-path "$MCACHE" -O -target "arm64-apple-macos$MIN_MACOS" -o "$BUILD/arm64" "${SOURCES[@]}" 2>"$BUILD/arm.log"; then
  cat "$BUILD/arm.log"; echo "❌ Build für Apple Silicon fehlgeschlagen"; exit 1
fi
if swiftc -module-cache-path "$MCACHE" -O -target "x86_64-apple-macos$MIN_MACOS" -o "$BUILD/x86_64" "${SOURCES[@]}" 2>"$BUILD/x86.log"; then
  lipo -create "$BUILD/arm64" "$BUILD/x86_64" -output "$APP/Contents/MacOS/$APP_NAME"
  echo "  ✓ Universal Binary (Apple Silicon + Intel), ab macOS $MIN_MACOS"
else
  cp "$BUILD/arm64" "$APP/Contents/MacOS/$APP_NAME"
  echo "  ✓ Apple Silicon, ab macOS $MIN_MACOS (Intel-Teil auf diesem Mac nicht baubar)"
fi
# Sicherheitsprüfung: Mindestversion im Binary muss zur Info.plist passen
BIN_MIN=$(vtool -show-build "$APP/Contents/MacOS/$APP_NAME" 2>/dev/null | awk '/minos/ {print $2; exit}')
if [ -n "$BIN_MIN" ] && [ "$BIN_MIN" != "$MIN_MACOS" ]; then
  echo "❌ Binary verlangt macOS $BIN_MIN statt $MIN_MACOS – Abbruch"; exit 1
fi

cp "$INFO_PLIST" "$APP/Contents/Info.plist"
if [ -d "$WEB_DIR" ]; then
  cp -RL "$WEB_DIR" "$APP/Contents/Resources/app"   # -L: Symlinks (z. B. auf web/) auflösen
  find "$APP/Contents/Resources/app" -name ".DS_Store" -delete
fi
[ -n "${APP_ICON:-}" ] && [ -f "$ROOT/$APP_ICON" ] && cp "$ROOT/$APP_ICON" "$APP/Contents/Resources/AppIcon.icns"

xattr -d com.apple.quarantine "$APP" 2>/dev/null || true
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" 2>/dev/null || true
touch "$APP"
rm -rf "$BUILD"
echo "✅ Fertig: $APP"
