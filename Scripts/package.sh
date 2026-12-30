#!/bin/zsh
# Packages JunkDroid for sharing: a universal (Apple silicon + Intel) app in a drag-to-install DMG.
#
#   Scripts/package.sh
#       Ad-hoc signed DMG. Recipients open it once via System Settings > Privacy & Security >
#       Open Anyway (a "How to open" note is included in the DMG).
#
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" NOTARY_PROFILE=junkdroid Scripts/package.sh
#       Signed and notarized DMG that opens without warnings. Needs an Apple Developer account.
#
# Output: dist/JunkDroid-<version>.dmg
set -euo pipefail
cd "${0:A:h}/.."

APP_NAME=JunkDroid
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
DMG="dist/$APP_NAME-$VERSION.dmg"

UNIVERSAL=1 ./build.sh

STAGING=$(mktemp -d)
trap 'rm -rf "$STAGING"' EXIT
ditto "build.noindex/$APP_NAME.app" "$STAGING/$APP_NAME.app"
ln -s /Applications "$STAGING/Applications"

if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  cat > "$STAGING/How to open JunkDroid.txt" <<'NOTE'
How to open JunkDroid

1. Drag JunkDroid into the Applications folder.
2. Open it. macOS says it can't verify the developer, because this copy isn't notarized by Apple.
   Click Done.
3. Open System Settings > Privacy & Security, scroll down, and click "Open Anyway" next to
   JunkDroid. Confirm with your password.

You only need to do this once. JunkDroid looks for new versions once a day and can install them itself.

Good to know
- Files you clean go to the Trash. Look through the Trash before you empty it: emptying is what
  frees the space, and it can't be undone.
- The build cache on the Containers page is the one thing deleted for good. JunkDroid asks before doing it.
- Undo works until you close the result screen. After that, drag things back out of the Trash.
- Under "Check first", only pick things you recognise.
- The first time you uninstall an app, macOS may ask you to allow JunkDroid under App Management.

Requires macOS 26 Tahoe or later.
NOTE
fi

mkdir -p dist
rm -f "$DMG"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGING" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG" >/dev/null

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
  if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
  fi
fi

echo "Created $DMG ($(du -h "$DMG" | cut -f1))"
