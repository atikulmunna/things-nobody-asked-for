#!/bin/zsh
# Packages macToys for sharing: a universal (Apple silicon + Intel) app in a drag-to-install DMG.
#
#   Scripts/package.sh
#       Ad-hoc signed DMG. Recipients open it once via System Settings > Privacy & Security >
#       Open Anyway (a "How to open" note is included in the DMG).
#
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" NOTARY_PROFILE=mactoys Scripts/package.sh
#       Signed and notarized DMG that opens without warnings. Needs an Apple Developer account;
#       create the profile once with:
#         xcrun notarytool store-credentials mactoys --apple-id you@example.com --team-id TEAMID
#
# Output: dist/macToys-<version>.dmg
set -euo pipefail
cd "${0:A:h}/.."

APP_NAME=macToys
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
DMG="dist/$APP_NAME-$VERSION.dmg"

UNIVERSAL=1 ./build.sh

STAGING=$(mktemp -d)
trap 'rm -rf "$STAGING"' EXIT
ditto "build.noindex/$APP_NAME.app" "$STAGING/$APP_NAME.app"
ln -s /Applications "$STAGING/Applications"
{
  echo "macToys is MIT licensed. It includes:"
  echo
  echo "MediaRemoteAdapter (BSD 3-Clause), https://github.com/ungive/mediaremote-adapter"
  echo
  cat Vendor/mediaremote-adapter/LICENSE
  echo
  echo "SwiftTerm (MIT), https://github.com/migueldeicaza/SwiftTerm"
  echo
  cat .build/checkouts/SwiftTerm/LICENSE 2>/dev/null || true
} > "$STAGING/Third-party licenses.txt"

if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  cat > "$STAGING/How to open macToys.txt" <<'NOTE'
How to open macToys

1. Drag macToys into the Applications folder.
2. Open it. macOS says it can't verify the developer, because this copy isn't notarized by Apple.
   Click Done.
3. Open System Settings > Privacy & Security, scroll down, and click "Open Anyway" next to
   macToys. Confirm with your password.

You only need to do this once. macToys then opens its Settings: switch on the tools you want and
click Allow next to each permission (Device Control and Data Access, and Screen & System Audio
Recording). It lives in your menu bar, as a 2x2 grid icon.

Using the standalone GlassClip, GlassNotch, GlassPin or GlassTerm? Quit them first: macToys
includes all four and imports their settings.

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
