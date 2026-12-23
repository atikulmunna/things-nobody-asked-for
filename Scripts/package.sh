#!/bin/zsh
# Makes dist/Mergrove-<version>.dmg for sharing: a universal (Apple silicon and Intel) app to drag into Applications.
# It is signed ad hoc, not notarized by Apple, so the DMG includes a note on opening it the first time.
set -euo pipefail
cd "${0:A:h}/.."
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
DMG="dist/Mergrove-$VERSION.dmg"
UNIVERSAL=1 ./build.sh

STAGING=$(mktemp -d); trap 'rm -rf "$STAGING"' EXIT
ditto build.noindex/Mergrove.app "$STAGING/Mergrove.app"
ln -s /Applications "$STAGING/Applications"
{ echo "Mergrove is MIT licensed. It includes Mermaid (MIT), https://github.com/mermaid-js/mermaid"; echo; cat Resources/mermaid.LICENSE.txt; } > "$STAGING/Third-party licenses.txt"
cat > "$STAGING/How to open Mergrove.txt" <<'NOTE'
How to open Mergrove

1. Drag Mergrove into the Applications folder.
2. Open it. macOS says it can't verify the developer, because this copy isn't notarized by Apple.
   Click Done.
3. Open System Settings > Privacy & Security, scroll down, and click "Open Anyway" next to
   Mergrove. Confirm with your password.

You only need to do this once. Then click "Sign in with GitHub" and enter the code Mergrove shows.

Requires macOS 26 Tahoe or later.
NOTE

mkdir -p dist; rm -f "$DMG"
hdiutil create -volname Mergrove -srcfolder "$STAGING" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG" >/dev/null
echo "Created $DMG ($(du -h "$DMG" | cut -f1))"
