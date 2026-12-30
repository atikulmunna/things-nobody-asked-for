#!/bin/zsh
# Updates a real copy of Mergrove, from looking for a new version to reopening as that one, with a release and a key made up
# for it. It opens Mergrove's window and uses the Applications folder, so it runs only on GitHub's Macs.
set -euo pipefail
cd "${0:A:h}/.."
[[ "${GITHUB_ACTIONS:-}" == true ]] || { echo "This opens windows and replaces /Applications/Mergrove.app, so it runs only on GitHub." >&2; exit 1; }
WORK=$(mktemp -d); APP=/Applications/Mergrove.app; ID=dev.local.Mergrove.updatetest; WEB=$WORK/web; HOST=http://localhost:8765
export MERGROVE_UPDATE_KEY=$WORK/key/update-signing.key
KEY=$(swift Scripts/release-signing.swift keygen)
./build.sh

# copy <place> <version> <build>
copy() {
  ditto build.noindex/Mergrove.app "$1"
  local change
  for change in "Set :CFBundleIdentifier $ID" "Set :CFBundleShortVersionString $2" "Set :CFBundleVersion $3" "Set :UpdateKey $KEY" "Set :UpdateFeed $HOST/mergrove.json" \
    "Set :UpdateFiles $HOST/" "Add :NSAppTransportSecurity dict" "Add :NSAppTransportSecurity:NSAllowsLocalNetworking bool true"; do
    /usr/libexec/PlistBuddy -c "$change" "$1/Contents/Info.plist"
  done
  codesign --force --sign - "$1"
}
copy "$APP" 0.0.1 1
copy "$WORK/image/Mergrove.app" 9.9.9 999
mkdir -p "$WEB/mergrove-v9.9.9"
hdiutil create -quiet -volname Mergrove -srcfolder "$WORK/image" -fs HFS+ -format UDZO "$WEB/mergrove-v9.9.9/Mergrove-9.9.9.dmg"
Scripts/release-files.sh "$WEB/mergrove-v9.9.9/Mergrove-9.9.9.dmg" "Made up for a test."
mv "$WEB/mergrove-v9.9.9/mergrove.json" "$WEB/"
python3 -m http.server 8765 --bind 127.0.0.1 --directory "$WEB" 2> "$WORK/asked" &

BINARY=$APP/Contents/MacOS/Mergrove
build() { /usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist" 2>/dev/null || true; }
open --env MERGROVE_UPDATE=1 --stderr "$WORK/said" "$APP"
for _ in {1..90}; do sleep 1; [[ $(build) == 999 ]] && pgrep -f "$BINARY" >/dev/null && ! defaults read "$ID" updating &>/dev/null && break; done

FAILED=0
check() { if eval "$2"; then echo "✔ $1"; else echo "✘ $1"; FAILED=1; fi; }
check "The new version is in place" '[[ $(build) == 999 ]]'
check "Its signature is intact" 'codesign --verify --deep --strict "$APP"'
check "It opened by itself" 'pgrep -f "$BINARY" >/dev/null'
check "It knows that the update is done" '! defaults read "$ID" updating &>/dev/null'
check "The old one and the download are gone" '[[ ! -e $APP.previous ]] && ! ls -d "$TMPDIR"/Mergrove\ Update* &>/dev/null'
check "The disk image is closed" '! hdiutil info | grep -q "Mergrove-9.9.9"'
if [[ $FAILED == 1 ]]; then echo "Asked for:"; cat "$WORK/asked"; echo "Said:"; cat "$WORK/said"; ls -l /Applications | grep -i mergrove; fi
exit $FAILED
