#!/bin/zsh
# Builds macToys.app with SwiftPM. Uses Xcode's toolchain when Xcode is installed, otherwise the
# Command Line Tools.
#   ./build.sh            build into ./build.noindex/macToys.app (this Mac's architecture;
#                         ".noindex" keeps Spotlight from listing a second macToys)
#   ./build.sh install    build, copy to /Applications (or ~/Applications) and relaunch
#
# Environment:
#   UNIVERSAL=1           build for Apple silicon and Intel
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)"
#                         sign for distribution (hardened runtime, timestamp); default is ad-hoc
set -euo pipefail
cd "${0:A:h}"

if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

APP_NAME=macToys
APP="build.noindex/$APP_NAME.app"
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" Resources/Info.plist)

if [[ "${UNIVERSAL:-0}" == "1" ]]; then
  ARCH_FLAGS=(--arch arm64 --arch x86_64)
  CLANG_ARCH_FLAGS=(-arch arm64 -arch x86_64)
else
  ARCH_FLAGS=(--arch "$(uname -m)")
  CLANG_ARCH_FLAGS=(-arch "$(uname -m)")
fi

swift build -c release "${ARCH_FLAGS[@]}"
BIN_DIR="$(swift build -c release "${ARCH_FLAGS[@]}" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
# Drop the debug map: it lists every object and source file by full path, which would put the
# builder's home folder (/Users/<name>/…) into the app.
strip -S "$APP/Contents/MacOS/$APP_NAME"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns Resources/tool-*.icns Resources/agent-*.png "$APP/Contents/Resources/"
# Clipboard History: emoji names and keywords.
cp Resources/emoji.json "$APP/Contents/Resources/"
# Glass Notch: now playing through MediaRemoteAdapter, plus the seek helper (Helpers/MediaRemoteSeek.m),
# both loaded by the system perl.
cp Vendor/mediaremote-adapter/mediaremote-adapter.pl "$APP/Contents/Resources/"
cp Vendor/mediaremote-adapter/LICENSE "$APP/Contents/Resources/MediaRemoteAdapter-LICENSE.txt"
ditto Vendor/mediaremote-adapter/MediaRemoteAdapter.framework "$APP/Contents/Frameworks/MediaRemoteAdapter.framework"
clang -dynamiclib -fobjc-arc -O2 -mmacosx-version-min=14.0 "${CLANG_ARCH_FLAGS[@]}" -framework Foundation \
  -o "$APP/Contents/Frameworks/MediaRemoteSeek.dylib" Helpers/MediaRemoteSeek.m
clang -dynamiclib -fobjc-arc -O2 -mmacosx-version-min=14.0 "${CLANG_ARCH_FLAGS[@]}" -framework Foundation \
  -o "$APP/Contents/Frameworks/MediaRemotePlayers.dylib" Helpers/MediaRemotePlayers.m

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  # Distribution signature: nested code first, hardened runtime, secure timestamp.
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" \
    "$APP/Contents/Frameworks/MediaRemoteAdapter.framework"
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" \
    "$APP/Contents/Frameworks/MediaRemoteSeek.dylib" "$APP/Contents/Frameworks/MediaRemotePlayers.dylib"
  codesign --force --options runtime --timestamp --entitlements Resources/macToys.entitlements \
    --sign "$SIGN_IDENTITY" "$APP"
else
  # Ad-hoc signature (runs locally; other Macs need "Open Anyway" once). The designated
  # requirement names the bundle ID instead of the binary's hash, so privacy permissions
  # (Accessibility, Screen Recording, Automation, folders) survive rebuilds and updates.
  codesign --force --sign - "$APP/Contents/Frameworks/MediaRemoteAdapter.framework"
  codesign --force --sign - "$APP/Contents/Frameworks/MediaRemoteSeek.dylib"
  codesign --force --sign - "$APP/Contents/Frameworks/MediaRemotePlayers.dylib"
  codesign --force --sign - --requirements "=designated => identifier \"$BUNDLE_ID\"" "$APP"
fi
codesign --verify --deep --strict "$APP"
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/$APP_NAME"))"

if [[ "${1:-}" == "install" ]]; then
  DEST=/Applications
  [[ -w "$DEST" ]] || DEST="$HOME/Applications"
  mkdir -p "$DEST"
  # SIGTERM makes macToys quit normally (Glass Notch stops its now-playing helper).
  pkill -x "$APP_NAME" 2>/dev/null || true
  sleep 1
  rm -rf "$DEST/$APP_NAME.app"
  ditto "$APP" "$DEST/$APP_NAME.app"
  # -g: a menu bar app; don't take the front from whatever you're using. env -i: `open` hands the
  # caller's environment to the app (and Xcode Terminal's shells), so launch it clean, as a login
  # item would be.
  env -i HOME="$HOME" USER="$USER" LOGNAME="$LOGNAME" ${SSH_AUTH_SOCK:+SSH_AUTH_SOCK="$SSH_AUTH_SOCK"} \
    /usr/bin/open -g "$DEST/$APP_NAME.app"
  echo "Installed to $DEST/$APP_NAME.app"
fi
