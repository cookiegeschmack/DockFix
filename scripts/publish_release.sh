#!/bin/bash
# Veröffentlicht eine neue Version als GitHub „Latest Release“ – installierte Apps finden sie automatisch.
#
#   ./scripts/publish_release.sh "Neu: Filter nach Kosten"          → Patch +1 (1.4.2 → 1.4.3)
#   ./scripts/publish_release.sh 1.5.0 "Großes Funktions-Update"     → feste Version
#   ./scripts/publish_release.sh                                     → letzte Commit-Nachricht als Notiz
#   Mehrere Punkte in der Notiz mit „;“ trennen.
#
# Ablauf:
#   1. Version bestimmen (höhere aus Info.plist / letztem Release, Patch +1)
#   2. Version in Info.plist (CFBundleShortVersionString + CFBundleVersion) und index.html (<meta name="app-version">) eintragen
#   3. „Was ist neu?“: fehlenden Changelog-Eintrag anlegen, Release-Notizen aus Titel + Punkten erzeugen
#   4. App + DMG bauen (build_dmg.sh)
#   5. Versionsdateien committen & pushen
#   6. Release mit <APP_NAME>.dmg erstellen/aktualisieren und als „Latest“ markieren, lokale DMG löschen
set -e
source "$(dirname "$0")/_config.sh"

if [[ "${1:-}" =~ ^[vV]?[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
  VER="${1#[vV]}"; NOTES="${2:-}"
else
  VER=""; NOTES="${1:-}"
fi

if [ -z "$VER" ]; then
  PLIST_VER=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$INFO_PLIST" 2>/dev/null || echo "1.0.0")
  GH_LATEST=$(gh release view --repo "$GITHUB_REPO" --json tagName -q .tagName 2>/dev/null || echo "")
  if [ -z "$GH_LATEST" ]; then
    VER="$PLIST_VER"                       # allererstes Release
  else
    VER=$(python3 - "$PLIST_VER" "$GH_LATEST" <<'PY'
import sys
def parse(v):
    p = [int(x) if x.isdigit() else 0 for x in (v or "").strip().lstrip("vV").split("-")[0].split(".") if x != ""]
    return (p + [0, 0, 0])[:3]
b = max(parse(sys.argv[1]), parse(sys.argv[2])); b[2] += 1
print(f"{b[0]}.{b[1]}.{b[2]}")
PY
)
  fi
fi
[ -z "$NOTES" ] && NOTES="$(git -C "$ROOT" log -1 --pretty=%B 2>/dev/null | head -n 1)"
[ -z "$NOTES" ] && NOTES="$APP_NAME Update v$VER"
TAG="v$VER"

echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "🚀 Release $APP_NAME $TAG"
echo "📝 $NOTES"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

# 2) Version eintragen
INDEX="$ROOT/${INDEX_HTML:-}"
python3 - "$INFO_PLIST" "$INDEX" "$VER" <<'PY'
import re, sys, os
plist, index, ver = sys.argv[1:4]
t = open(plist, encoding="utf-8").read()
t = re.sub(r"(<key>CFBundleVersion</key>\s*<string>)[^<]+(</string>)", rf"\g<1>{ver}\2", t)
t = re.sub(r"(<key>CFBundleShortVersionString</key>\s*<string>)[^<]+(</string>)", rf"\g<1>{ver}\2", t)
open(plist, "w", encoding="utf-8").write(t)
if index and os.path.isfile(index):
    h = open(index, encoding="utf-8").read()
    h = re.sub(r'(<meta name="app-version" content=")[^"]*(")', rf"\g<1>{ver}\2", h)
    open(index, "w", encoding="utf-8").write(h)
PY

# 3) Changelog & Release-Notizen
CHANGELOG="$ROOT/${CHANGELOG_JS:-}"
NOTES_FILE=$(mktemp)
python3 - "$CHANGELOG" "$VER" "$NOTES" "$NOTES_FILE" <<'PY'
import re, sys, json, datetime, os
path, ver, notes, out = sys.argv[1:5]
lines = []
if path and os.path.isfile(path):
    src = open(path, encoding="utf-8").read()
    if f"version: '{ver}'" not in src:
        items = [x.strip() for x in re.split(r";|\n", notes) if x.strip()] or ["Verbesserungen und Fehlerbehebungen."]
        title = items[0] if len(items) == 1 else "Update"
        entry = "\n  {\n    version: '%s',\n    date: '%s',\n    title: %s,\n    items: [\n%s\n    ]\n  }," % (
            ver, datetime.date.today().isoformat(), json.dumps(title, ensure_ascii=False),
            ",\n".join("      " + json.dumps(i, ensure_ascii=False) for i in items))
        src = src.replace("// @@CHANGELOG_START@@", "// @@CHANGELOG_START@@" + entry, 1)
        open(path, "w", encoding="utf-8").write(src)
        print(f"  ✓ Changelog-Eintrag für v{ver} angelegt")
    m = re.search(r"version: '%s'.*?title: (\"[^\"]*\"|'[^']*').*?items: \[(.*?)\]" % re.escape(ver), src, re.S)
    if m:
        found = re.findall(r"(?:'((?:[^'\\]|\\.)*)'|\"((?:[^\"\\]|\\.)*)\")", m.group(2))
        lines = [f"## Was ist neu – {m.group(1)[1:-1]}", ""] + [f"- {a or b}" for a, b in found]
open(out, "w", encoding="utf-8").write("\n".join(lines) or notes)
PY

# 4) Bauen
bash "$UF_SCRIPTS/build_dmg.sh"

# 5) Versionsdateien committen
CHANGED=("$INFO_PLIST")
[ -f "$INDEX" ] && CHANGED+=("$INDEX")
[ -f "$CHANGELOG" ] && CHANGED+=("$CHANGELOG")
if ! git -C "$ROOT" diff --quiet -- "${CHANGED[@]}"; then
  git -C "$ROOT" add "${CHANGED[@]}"
  git -C "$ROOT" commit -m "chore(release): $TAG – $NOTES" || true
  git -C "$ROOT" push || true
fi

# 6) Release
if command -v gh >/dev/null 2>&1; then
  if gh release view "$TAG" --repo "$GITHUB_REPO" >/dev/null 2>&1; then
    gh release upload "$TAG" "$DMG" --repo "$GITHUB_REPO" --clobber
    gh release edit "$TAG" --repo "$GITHUB_REPO" --title "$APP_NAME $TAG" --notes-file "$NOTES_FILE" --latest
  else
    gh release create "$TAG" "$DMG" --repo "$GITHUB_REPO" --title "$APP_NAME $TAG" --notes-file "$NOTES_FILE" --latest
  fi
  rm -f "$NOTES_FILE" "$DMG"
  echo "✅ $TAG ist als Latest Release live: https://github.com/$GITHUB_REPO/releases/tag/$TAG"
  echo "   (Lokale DMG gelöscht – bei Bedarf: gh release download $TAG -p $APP_NAME.dmg --repo $GITHUB_REPO)"
else
  echo "⚠️  gh CLI fehlt – $DMG liegt lokal bereit, Release bitte manuell erstellen."
fi
