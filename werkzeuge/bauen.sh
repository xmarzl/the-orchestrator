#!/bin/zsh
# Baut "The Orchestrator.app" nach dist/ (Release). Braucht nur die Command Line Tools, kein Xcode.
# Zeichnet Bilder und Logo neu nach docs/bilder/. Schreibt nur nach .build/, docs/bilder/ und dist/. Startet nichts.
# BAUEN_OHNE_BILDER=1 lässt docs/bilder/ unverändert (Einrichtung, Release): das Icon kommt dann aus dem vorhandenen logo.png.
set -euo pipefail
R="${0:A:h:h}"
cd "$R"
swift build -c release 2>&1 | grep -v "search path" | tail -3
[[ -n "${BAUEN_OHNE_BILDER:-}" ]] || .build/release/bilder docs/bilder
APP="$R/dist/The Orchestrator.app"
A="$APP/Contents"
rm -rf "$R/dist/Leitstand.app" "$APP"
mkdir -p "$A/MacOS" "$A/Resources"
cp .build/release/Leitstand "$A/MacOS/TheOrchestrator"

# App-Icon aus docs/bilder/logo.png
I="$(mktemp -d "${TMPDIR:-/tmp}/orchestrator-icon.XXXXXX")/AppIcon.iconset"
mkdir -p "$I"
for g in 16 32 128 256 512; do
  sips -z $g $g docs/bilder/logo.png --out "$I/icon_${g}x${g}.png" >/dev/null
  sips -z $((g*2)) $((g*2)) docs/bilder/logo.png --out "$I/icon_${g}x${g}@2x.png" >/dev/null
done
iconutil -c icns "$I" -o "$A/Resources/AppIcon.icns"
rm -rf "${I:h}"

cat > "$A/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>The Orchestrator</string>
  <key>CFBundleDisplayName</key><string>The Orchestrator</string>
  <key>CFBundleIdentifier</key><string>local.the-orchestrator</string>
  <key>CFBundleExecutable</key><string>TheOrchestrator</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$(tr -d '[:space:]' < VERSION)</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP" 2>/dev/null || true
echo "fertig: $APP"
