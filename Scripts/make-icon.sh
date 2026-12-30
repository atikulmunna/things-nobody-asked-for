#!/bin/zsh
# Redraws Resources/AppIcon.icns from Sources/JunkDroid/DroidArt.swift.
set -euo pipefail
cd "${0:A:h}/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
xcrun swiftc -parse-as-library -o "$WORK/make-icon" Scripts/make-icon.swift Sources/JunkDroid/DroidArt.swift
"$WORK/make-icon" "$WORK"
iconutil -c icns -o Resources/AppIcon.icns "$WORK/AppIcon.iconset"
echo "Wrote Resources/AppIcon.icns"
