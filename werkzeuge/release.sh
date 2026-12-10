#!/bin/zsh
# Baut die App und packt sie als dist/The-Orchestrator-<VERSION>.zip zum Herunterladen. Lädt nichts hoch.
# Die App ist nur ad hoc signiert, nicht notarisiert: macOS fragt beim ersten Start nach (siehe README).
set -euo pipefail
R="${0:A:h:h}"
V="$(tr -d '[:space:]' < "$R/VERSION")"
APP="$R/dist/The Orchestrator.app"
ZIP="$R/dist/The-Orchestrator-$V.zip"

BAUEN_OHNE_BILDER=1 zsh "$R/werkzeuge/bauen.sh"
IST="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
[[ "$IST" == "$V" ]] || { print -r -- "Fehler: Info.plist hat Version $IST, VERSION sagt $V" >&2; exit 1; }

rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
print -r -- "zip:     $ZIP"
print -r -- "sha256:  $(shasum -a 256 "$ZIP" | awk '{print $1}')"
print -r -- "Architektur: $(lipo -archs "$APP/Contents/MacOS/TheOrchestrator")"
