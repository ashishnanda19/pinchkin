#!/bin/zsh
# Updates a throwaway copy of the app for real: finds, installs, quits and opens the new version. About 20 s.
# The copy has its own bundle id, so the installed app, its settings and its permissions are left alone. A second notch shows meanwhile.
# APP is an optimised build with the probes, PLACE the folder in which the copy is updated.
cd "${0:A:h:h}" || exit 1
set -e -o pipefail
APP=${APP:-$PWD/DerivedData/stage/Build/Products/Release/Pinchkin.app}
PLACE=${PLACE:-/Applications}
KEY=${KEY:-$HOME/Library/Application Support/NotchStage Release/update-key}
id=local.notchstage.updatetest; copy="$PLACE/Pinchkin Update Test.app"; binary="$copy/Contents/MacOS/Pinchkin"
[[ ! -e "$copy" ]] || { echo "FAIL $copy is already there"; exit 1; }
work=$(mktemp -d); log=$work/log; touch $log
copies() { pgrep -f "^$binary" || true; }
cleanup() {
  for pid in $(copies); do kill $pid; done
  for _ in {1..50}; do [[ -z "$(copies)" ]] && break; sleep 0.1; done
  rm -rf "$work" "$copy"
  defaults delete $id >/dev/null 2>&1 || true
  rm -rf "$HOME/Library/Application Support/$id" "$HOME/Library/Caches/$id"
}
trap cleanup EXIT

make() { # folder, version, build
  mkdir -p "$1"; ditto "$APP" "$1/Pinchkin Update Test.app"
  local info="$1/Pinchkin Update Test.app/Contents/Info.plist"
  plutil -replace CFBundleIdentifier -string $id "$info"
  plutil -replace CFBundleShortVersionString -string $2 "$info"
  plutil -replace CFBundleVersion -string $3 "$info"
  codesign --force --options runtime --entitlements NotchStage.entitlements --sign - "$1/Pinchkin Update Test.app" 2>/dev/null
}
make "$PLACE" 9.0 900
make $work/new 9.1 901
# As for everybody who comes from a version before 0.1.16: the old app has a local signature, the new one the permanent one.
scripts/sign.sh "$work/new/Pinchkin Update Test.app"
diskutil image create from $work/new $work/update.dmg >/dev/null
swiftc -o $work/sign scripts/update/main.swift Packages/Updates/Sources/Updates/Release.swift
$work/sign sign "$KEY" $work/update.dmg 9.1 901 27.0 "A test" >$work/update.json

# Opened as the user would, so macOS judges the copy itself and not the terminal.
open -n -g --env NOTCH_UPDATE_FEED=$work/update.json --env NOTCH_PROBE_MODE=update --env NOTCH_PROBE_LOG=$log "$copy"
for _ in {1..50}; do old=$(copies | head -1); [[ -n "$old" ]] && break; sleep 0.1; done
[[ -n "$old" ]] || { echo "FAIL the copy did not start"; exit 1; }
for _ in {1..300}; do new=$(copies | grep -vx $old | head -1 || true); [[ -n "$new" ]] && break; grep -q FAIL $log && break; sleep 0.1; done
cat $log
[[ -n "$new" ]] || { echo "FAIL the new version did not open"; exit 1; }
kill -0 $old 2>/dev/null && { echo "FAIL the old version still runs"; exit 1; }
[[ "$(plutil -extract CFBundleShortVersionString raw "$copy/Contents/Info.plist")" == 9.1 ]] || { echo "FAIL the app was not replaced"; exit 1; }
codesign --verify --deep --strict "$copy" || { echo "FAIL the signature"; exit 1; }
arguments=$(ps -o args= -p $new); [[ "$arguments" == *"-updatedFrom 9.0" ]] || { echo "FAIL started with $arguments"; exit 1; }
sleep 3
kill -0 $new 2>/dev/null || { echo "FAIL the new version ended"; exit 1; }
[[ "$(copies | wc -l | tr -d ' ')" == 1 ]] || { echo "FAIL more than one copy runs"; exit 1; }
ls -d "$PLACE"/*Update\ Test* | wc -l | grep -q " 1$" || { echo "FAIL something was left in $PLACE"; exit 1; }
echo "PASS the old version closed, the new one is in its place and runs"
