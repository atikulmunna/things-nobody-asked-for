#!/bin/zsh
# Builds build.noindex/Mergrove.app with Xcode's toolchain. `./build.sh run` also opens it, `./build.sh install` puts it in Applications.
# UNIVERSAL=1 builds for Apple silicon and Intel.
set -euo pipefail
cd "${0:A:h}"
[[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]] && export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
ARCHS=(--arch "$(uname -m)"); [[ "${UNIVERSAL:-0}" == 1 ]] && ARCHS=(--arch arm64 --arch x86_64)
swift build -c release --product Mergrove "${ARCHS[@]}"
APP=build.noindex/Mergrove.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release "${ARCHS[@]}" --show-bin-path)/Mergrove" "$APP/Contents/MacOS/"
strip -S "$APP/Contents/MacOS/Mergrove" # removes the paths of this Mac's folders
# SwiftPM records the deployment target as the SDK version, and macOS picks the app's look from that number.
BIN="$APP/Contents/MacOS/Mergrove"
vtool -set-build-version macos 26.0 "$(xcrun --sdk macosx --show-sdk-version)" -replace -output "$BIN" "$BIN" 2>/dev/null
cp Resources/Info.plist "$APP/Contents/"
cp Resources/mermaid* "$APP/Contents/Resources/"
# The icon is an Icon Composer document, so macOS draws its glass, dark, clear and tinted versions itself.
xcrun actool Resources/AppIcon.icon --compile "$APP/Contents/Resources" --app-icon AppIcon --platform macosx \
  --minimum-deployment-target 26.0 --output-partial-info-plist .build/icon.plist --errors --warnings > .build/icon.log || { cat .build/icon.log; exit 1; }
codesign --force --sign - --requirements '=designated => identifier "dev.local.Mergrove"' "$APP"
echo "Built $APP ($(lipo -archs "$BIN"))"
if [[ "${1:-}" == run ]]; then open "$APP"; fi
if [[ "${1:-}" == install ]]; then rm -rf /Applications/Mergrove.app; ditto "$APP" /Applications/Mergrove.app; echo "Installed in Applications"; fi
