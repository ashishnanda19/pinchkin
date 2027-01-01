#!/bin/zsh
# Builds the Release app, checks it, and packs it into dist/NAME-VERSION.dmg.
# Laying out the window needs the Finder: macOS may ask once whether the terminal may control it, and a window opens for a moment.
# PLAIN=1 skips the layout.
cd "${0:A:h:h}" || exit 1
set -e -o pipefail
APP=$PWD/DerivedData/release/Build/Products/Release/Pinchkin.app
work=$(mktemp -d); device=""
cleanup() { [[ -z "$device" ]] || diskutil eject $device >/dev/null 2>&1 || true; rm -rf "$work"; }
trap cleanup EXIT
fail() { echo "FAIL $1"; exit 1; }
# Every file with its hash and every link with its target. diff follows the links of a framework in circles.
contents() { (cd "$1"; find . -type f -exec shasum -a 256 {} + | sort -k2; find . -type l -exec stat -f '%N -> %Y' {} + | sort); }

# 1. Build. An old app must not survive a failed build.
rm -rf "$APP"
xcodebuild -project NotchStage.xcodeproj -scheme NotchStage -configuration Release -derivedDataPath DerivedData/release build >$work/build.log 2>&1 \
  || { grep "error:" $work/build.log; fail "the build"; }
name=$(plutil -extract CFBundleName raw "$APP/Contents/Info.plist"); version=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
scripts/sign.sh "$APP"

# 2. What must not leave this Mac.
binary="$APP/Contents/MacOS/$name"
codesign --verify --deep --strict "$APP" || fail "the signature"
codesign -d --entitlements - --xml "$APP" 2>/dev/null >$work/entitlements.plist
grep -q get-task-allow $work/entitlements.plist && fail "other programs may debug this app"
for right in personal-information.calendars automation.apple-events device.audio-input; do grep -q $right $work/entitlements.plist || fail "the entitlement $right is missing"; done
for file in "$binary" "$APP/Contents/Helpers/MediaRemoteAdapterTestClient" "$APP/Contents/Frameworks/MediaRemoteAdapter.framework/MediaRemoteAdapter"; do
  # Through a file: grep -q ends early, and the broken pipe would count as an error.
  codesign -dv "$file" 2>$work/signature
  grep -q "flags=.*runtime" $work/signature || fail "no hardened runtime: $file"
  strings -a "$file" >$work/strings
  ! grep -q "$HOME" $work/strings || fail "paths of this Mac in $file"
done
strings -a "$binary" >$work/strings
! grep -qE "NOTCH_PROBE|Paper Lanterns" $work/strings || fail "test code in the app"
[[ -s "$APP/Contents/Resources/mediaremote-adapter-LICENSE.txt" ]] || fail "the licence of mediaremote-adapter is missing"
echo "PASS $name $version is ready to be packed"

# 3. A writable image with the app, a link to Applications and a picture.
diskutil image create blank --format RAW --size 60m --volumeName "$name" $work/draft.dmg >/dev/null
volume=$work/volume
if [[ -z "$PLAIN" ]]; then volume="/Volumes/$name"; [[ ! -e "$volume" ]] || fail "eject $volume first"; fi
attach=(diskutil image attach); if [[ -n "$PLAIN" ]]; then mkdir $volume; attach+=(--nobrowse --mountPoint $volume); fi
device=$($attach $work/draft.dmg | grep -oE '/dev/disk[0-9]+' | head -1)
[[ -d "$volume" && -n "$device" ]] || fail "the draft was not mounted"
ditto "$APP" "$volume/$name.app"
ln -s /Applications "$volume/Applications"
if [[ -z "$PLAIN" ]]; then
  mkdir "$volume/.background"
  swiftc -o $work/picture scripts/dmg/main.swift
  $work/picture "$volume/.background/picture.tiff" "$name"
  # Gives up after a minute, so a question of macOS that nobody answers does not block the script.
  osascript - "$name" <<'SCRIPT' >/dev/null || fail "the Finder did not lay out the window. Allow it under Privacy & Security > Automation, or use PLAIN=1"
on run {diskName}
  with timeout of 60 seconds
    tell application "Finder"
      tell disk diskName
        open
        -- The Finder does not save what is changed before the window has settled.
        delay 1
        set theWindow to container window
        set current view of theWindow to icon view
        set toolbar visible of theWindow to false
        set statusbar visible of theWindow to false
        set pathbar visible of theWindow to false
        set bounds of theWindow to {200, 160, 840, 588}
        set theOptions to icon view options of theWindow
        set arrangement of theOptions to not arranged
        set icon size of theOptions to 128
        set text size of theOptions to 13
        set background picture of theOptions to file ".background:picture.tiff"
        set position of item (diskName & ".app") to {170, 215}
        set position of item "Applications" to {470, 215}
        update without registering applications
        delay 1
        close container window
      end tell
    end tell
  end timeout
end run
SCRIPT
  stored() { strings -a "$volume/.DS_Store" 2>/dev/null >$work/layout; grep -qF "{640, 428}}" $work/layout && grep -q "picture.tiff" $work/layout; }
  for _ in {1..100}; do stored && break; sleep 0.1; done
  stored || fail "the Finder did not save the layout"
fi
rm -rf "$volume/.fseventsd"
sync
for _ in {1..20}; do diskutil eject $device >/dev/null 2>&1 && { device=""; break; }; sleep 0.5; done
[[ -z "$device" ]] || fail "the draft is still in use"

# 4. The compressed image.
mkdir -p dist
dmg=$PWD/dist/$name-$version.dmg
rm -f "$dmg"
diskutil image create from --format ULFO $work/draft.dmg "$dmg" >$work/pack.log 2>&1 || { cat $work/pack.log; fail "packing"; }
codesign --sign - "$dmg"

# 5. What a user gets is what was built.
mkdir $work/check
device=$(diskutil image attach --readOnly --nobrowse --mountPoint $work/check "$dmg" | grep -oE '/dev/disk[0-9]+' | head -1)
codesign --verify "$dmg" || fail "the signature of the image"
codesign --verify --deep --strict "$work/check/$name.app" || fail "the signature inside the image"
[[ "$(contents "$APP")" == "$(contents "$work/check/$name.app")" ]] || fail "the app inside the image differs"
[[ "$(readlink "$work/check/Applications")" == /Applications ]] || fail "the link to Applications"
echo "PASS the app inside the image is the one that was built"
echo "$dmg, $(du -h "$dmg" | cut -f1 | tr -d ' '), SHA-256 $(shasum -a 256 "$dmg" | cut -d' ' -f1)"
