#!/bin/zsh
# Makes the files that let installed copies of JunkDroid find a release and trust it, next to its DMG:
#   SHA256SUMS, SHA256SUMS.sig   go into the release together with the DMG
#   junkdroid.json                goes to updates/junkdroid.json on the main branch, once the release is up
#
#   Scripts/release-files.sh dist/JunkDroid-1.0.0.dmg "One or two sentences on what's new."
#
# Version and build come from the app in the DMG. The question about the update shows the sentences, so keep them short and
# plain. Signing needs the key described in release-signing.swift.
set -euo pipefail
cd "${0:A:h}/.."
[[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]] && export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
DMG=${${1:?Usage: Scripts/release-files.sh DMG [NOTES]}:A}; NOTES=${2:-}; DIR=${DMG:h}

MOUNT=$(mktemp -d); trap 'hdiutil detach "$MOUNT" -quiet 2>/dev/null; rmdir "$MOUNT" 2>/dev/null' EXIT
hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$MOUNT" "$DMG" >/dev/null
info() { /usr/libexec/PlistBuddy -c "Print :$1" "$MOUNT/JunkDroid.app/Contents/Info.plist"; }
VERSION=$(info CFBundleShortVersionString); BUILD=$(info CFBundleVersion); KEY=$(info UpdateKey)
[[ $BUILD == <-> ]] || { echo "The build of the app in the DMG isn't a number: $BUILD" >&2; exit 1; }
[[ $KEY == "$(swift Scripts/release-signing.swift public)" ]] || { echo "The app in the DMG trusts another key than the one that signs." >&2; exit 1; }

(cd "$DIR" && shasum -a 256 "${DMG:t}" > SHA256SUMS)
swift Scripts/release-signing.swift sign "$DIR/SHA256SUMS"
VERSION=$VERSION BUILD=$BUILD FILE=${DMG:t} NOTES=$NOTES python3 -I -c '
import json, os
e = os.environ
print(json.dumps({"version": e["VERSION"], "build": int(e["BUILD"]), "tag": "junkdroid-v" + e["VERSION"], "dmg": e["FILE"], "notes": e["NOTES"]}, indent=2, ensure_ascii=False))
' > "$DIR/junkdroid.json"
echo "Made SHA256SUMS, SHA256SUMS.sig and junkdroid.json in $DIR for JunkDroid $VERSION (build $BUILD)"
