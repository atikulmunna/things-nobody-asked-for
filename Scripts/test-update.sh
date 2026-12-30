#!/bin/zsh
# Updates a real copy of JunkDroid, from looking for a new version to reopening as that one, with a release
# and a key made up for it. The copy has its own bundle ID and shows made-up files, so your own JunkDroid,
# its settings and your files stay out of it. It opens a window for a few seconds.
#
#   Scripts/test-update.sh            in a temporary folder
#   Scripts/test-update.sh FOLDER     in that folder, such as /Applications on one of GitHub's Macs
set -euo pipefail
cd "${0:A:h}/.."
WORK=$(mktemp -d); FOLDER=${1:-$WORK/Applications}; mkdir -p "$FOLDER"; FOLDER=${FOLDER:A}
APP="$FOLDER/JunkDroid.app"; ID=io.github.atikulmunna.junkdroid.updatetest; WEB=$WORK/web; PORT=8766; HOST=http://localhost:$PORT
BINARY=$APP/Contents/MacOS/JunkDroid; LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
[[ ! -e $APP ]] || { echo "$APP is there already and stays as it is." >&2; exit 1; }
export JUNKDROID_UPDATE_KEY=$WORK/key/update-signing.key

SERVER=
cleanup() {
  # Only the copy made here, by its full path.
  pkill -f "^$BINARY" 2>/dev/null || true
  [[ -n $SERVER ]] && kill $SERVER 2>/dev/null
  sleep 1
  # The made-up files of a copy that was stopped.
  local demo
  for demo in "${TMPDIR%/}"/JunkDroidDemo-*.noindex(N/); do
    kill -0 "${${demo##*-}%.noindex}" 2>/dev/null || rm -rf "$demo"
  done
  "$LSREGISTER" -u "$APP" 2>/dev/null || true
  rm -rf "$APP" "$WORK"
  defaults delete "$ID" &>/dev/null || true
  rm -f "$HOME/Library/Preferences/$ID.plist"
}
trap cleanup EXIT

KEY=$(swift Scripts/release-signing.swift keygen)
[[ -n ${SKIP_BUILD:-} ]] || ./build.sh

# copy <place> <version> <build>
copy() {
  ditto build.noindex/JunkDroid.app "$1"
  local change
  for change in "Set :CFBundleIdentifier $ID" "Set :CFBundleShortVersionString $2" "Set :CFBundleVersion $3" "Set :UpdateKey $KEY" "Set :UpdateFeed $HOST/junkdroid.json" \
    "Set :UpdateFiles $HOST/" "Add :NSAppTransportSecurity dict" "Add :NSAppTransportSecurity:NSAllowsLocalNetworking bool true" \
    "Add :LSEnvironment dict" "Add :LSEnvironment:JUNKDROID_DEMO string 1"; do
    /usr/libexec/PlistBuddy -c "$change" "$1/Contents/Info.plist"
  done
  codesign --force --sign - --requirements "=designated => identifier \"$ID\"" "$1"
}
copy "$APP" 0.0.1 1
copy "$WORK/image.noindex/JunkDroid.app" 9.9.9 999
mkdir -p "$WEB/junkdroid-v9.9.9"
hdiutil create -quiet -volname "JunkDroid Test" -srcfolder "$WORK/image.noindex" -fs HFS+ -format UDZO "$WEB/junkdroid-v9.9.9/JunkDroid-9.9.9.dmg"
Scripts/release-files.sh "$WEB/junkdroid-v9.9.9/JunkDroid-9.9.9.dmg" "Made up for a test."
mv "$WEB/junkdroid-v9.9.9/junkdroid.json" "$WEB/"
python3 -m http.server $PORT --bind 127.0.0.1 --directory "$WEB" 2> "$WORK/asked" & SERVER=$!

build() { /usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist" 2>/dev/null || true; }
open -n --env JUNKDROID_UPDATE=1 --stderr "$WORK/said" "$APP"
for _ in {1..90}; do sleep 1; [[ $(build) == 999 ]] && pgrep -f "^$BINARY" >/dev/null && ! defaults read "$ID" updating &>/dev/null && break; done

FAILED=0
check() { if eval "$2"; then echo "✔ $1"; else echo "✘ $1"; FAILED=1; fi; }
check "The new version is in place" '[[ $(build) == 999 ]]'
check "Its signature is intact" 'codesign --verify --deep --strict "$APP"'
check "It opened by itself" 'pgrep -f "^$BINARY" >/dev/null'
check "It knows that the update is done" '! defaults read "$ID" updating &>/dev/null'
check "The old one and the download are gone" '[[ ! -e $APP.previous && ! -e "${TMPDIR%/}/JunkDroid Update 999.noindex" ]]'
check "The disk image is closed" '! hdiutil info | grep -q "JunkDroid-9.9.9"'
if [[ $FAILED == 1 ]]; then echo "Asked for:"; cat "$WORK/asked"; echo "Said:"; cat "$WORK/said"; ls -l "$FOLDER"; fi
exit $FAILED
