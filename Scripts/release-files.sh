#!/bin/zsh
# The files that let installed copies of macToys find a release and trust it, next to its DMG:
#
#   SHA256SUMS, SHA256SUMS.sig   upload both with the DMG (gh release create … DMG SHA256SUMS SHA256SUMS.sig)
#   mactoys.json                 then, once the release is up, commit it to main as updates/mactoys.json
#
#   Scripts/release-files.sh dist/macToys-1.0.10.dmg 1.0.10 "One or two sentences on what's new."
#
# The second argument is the release's name as published (1.0.9-b for a letter release); the build
# number comes from the app inside the DMG. The notes appear in the update notification and alert,
# so keep them short and plain (no Markdown). Signing needs ~/.mactoys/update-signing.key.
set -euo pipefail
cd "${0:A:h}/.."

DMG=${1:?Usage: Scripts/release-files.sh DMG RELEASE-NAME [NOTES]}
RELEASE=${2:?Usage: Scripts/release-files.sh DMG RELEASE-NAME [NOTES]}
NOTES=${3:-}
DIR=${DMG:h}
NAME=${DMG:t}

# The build and bundle ID of the app in the DMG, as the updater will check them.
MOUNT=$(mktemp -d)
trap 'hdiutil detach "$MOUNT" -quiet 2>/dev/null; rmdir "$MOUNT" 2>/dev/null' EXIT
hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$MOUNT" "$DMG" >/dev/null
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$MOUNT/macToys.app/Contents/Info.plist")
ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$MOUNT/macToys.app/Contents/Info.plist")
hdiutil detach "$MOUNT" -quiet
[[ $ID == io.github.atikulmunna.mactoys ]] || { echo "The DMG's app is $ID, not macToys." >&2; exit 1; }
[[ $BUILD == <-> ]] || { echo "The DMG's app has no numeric build ($BUILD)." >&2; exit 1; }

(cd "$DIR" && shasum -a 256 "$NAME" > SHA256SUMS)
swift Scripts/release-signing.swift sign "$DIR/SHA256SUMS" >/dev/null

RELEASE="$RELEASE" BUILD="$BUILD" DMGNAME="$NAME" NOTES="$NOTES" OUT="$DIR/mactoys.json" python3 -I -c '
import json, os
manifest = {"version": os.environ["RELEASE"], "build": int(os.environ["BUILD"]),
            "tag": "mactoys-v" + os.environ["RELEASE"], "dmg": os.environ["DMGNAME"]}
if os.environ["NOTES"]:
    manifest["notes"] = os.environ["NOTES"]
with open(os.environ["OUT"], "w") as f:
    json.dump(manifest, f, indent=2, ensure_ascii=False)
    f.write("\n")
'
echo "Wrote $DIR/SHA256SUMS, $DIR/SHA256SUMS.sig and $DIR/mactoys.json (macToys $RELEASE, build $BUILD)"
