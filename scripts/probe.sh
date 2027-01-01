#!/bin/zsh
# Launches the Debug app, drives it through its states, checks focus and click-through,
# and saves a picture of the notch area for each state in DerivedData/probe/.
# Usage: probe.sh [behaviour|access|shelf|files|arrival|player|tools|widgets|first|notices|real-notices|chat|settings|welcome|welcome-empty|welcome-broken|looks|motion|smooth|cost|spaces|stage|lock-stage|music|music-stage|music-controls|music-drift]   Set APP to test another build. Build first. The app is quit at the end.
# The `music` modes use the real player, Music or Spotify, whichever is active. `music` and `music-stage` only read it; the second also shows its song and lyrics on the Stage. `music-controls` plays, pauses, skips and seeks in it, then puts it back.
# `chat` asks the real Claude and ChatGPT one short question each, which counts against the plans of the user.
# GROUND=1 puts a plain ground behind everything, for pictures that others may see.
# FILM=FOLDER takes the pictures with only our windows in them, over the `ground.jpg` of that folder (see film.sh).
# LENS=1 turns the bending glass on for this run. The app then starts from this shell and uses the
# terminal's Screen Recording permission, because every new build loses the app's own.
cd "${0:A:h:h}" || exit 1
APP=${APP:-$PWD/DerivedData/Build/Products/Debug/Pinchkin.app}
OUT=$PWD/DerivedData/probe; mkdir -p $OUT; 
# Not in the project folder: an app that opens a file on the Desktop makes macOS ask for permission and wait.
LOG=$(mktemp -t notchstage-probe)
if pgrep -f "$APP" >/dev/null; then echo "Pinchkin is already running; quit it first"; exit 1; fi
# Every build here has the same bundle id. With the permanent signature macOS takes them for one app, and a test build
# cannot spoil the permissions of the installed one.
[[ -f "$HOME/Library/Application Support/NotchStage Release/signing.pem" ]] && { scripts/sign.sh "$APP" || exit 1; }
if [[ "$1" == spaces ]]; then
  # A small app that goes full screen for a few seconds, and then draws in the notch.
  OTHER=$OUT/NotchTest.app; mkdir -p $OTHER/Contents/MacOS
  cat >$OTHER/Contents/Info.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>local.notchstage.test</string><key>CFBundleName</key><string>NotchTest</string>
<key>CFBundleExecutable</key><string>NotchTest</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>
PLIST
  swiftc -o $OTHER/Contents/MacOS/NotchTest scripts/spaces/main.swift && codesign --force --sign - $OTHER 2>/dev/null || exit 1
fi
# The Stage would cost time and cover the desktop during the other checks.
case "$1" in stage|lock-stage) STAGE=whilePlaying;; music-stage) STAGE=always;; *) STAGE=${STAGE:-off};; esac
stageArgs=(-stage.mode $STAGE)
# The welcome decides about the Stage itself.
[[ "$1" == welcome* ]] && stageArgs=()
if [[ -n "$LENS" ]]; then
  NOTCH_PROBE_LOG=$LOG NOTCH_PROBE_MODE=${1:-behaviour} "$APP/Contents/MacOS/Pinchkin" -notch.bendingGlass YES $stageArgs >/dev/null 2>&1 &!
else
  if [[ -n "$FILM" ]]; then
    film=$(mktemp -d); cp -R "$FILM/" $film; swiftc -swift-version 5 -parse-as-library -o $film/capture scripts/film/main.swift || exit 1
    [[ "$1" == notices ]] || stageArgs+=(-tools.notices NO)
  fi
  open -n -g ${FILM:+--env} ${FILM:+NOTCH_FILM=$film} ${GROUND:+--env} ${GROUND:+NOTCH_PROBE_GROUND=1} --env NOTCH_PROBE_LOG=$LOG --env NOTCH_PROBE_MODE=${1:-behaviour} $APP --args -notch.bendingGlass NO $stageArgs
fi
# macOS keeps the wallpaper of every Space in this file. The Stage must never change it.
WALLPAPER="$HOME/Library/Application Support/com.apple.wallpaper/Store/Index.plist"
before=$(shasum "$WALLPAPER" 2>/dev/null)
typeset -A shot
# Only a part of the screen: take X,Y,W,H OUT.png
take() { if [[ -n "$FILM" ]]; then $film/capture $(pgrep -f "$APP/Contents/MacOS/Pinchkin" | head -1) "$2" $1 2 >/dev/null; else screencapture -x -R $1 "$2"; fi }
# The drift probe plays for up to four minutes.
for _ in {1..$([[ "$1" == music-drift ]] && echo 2600 || echo 1800)}; do
  grep '^SHOT' $LOG | sed 's/^SHOT //' | while read -r name; do
    [[ -n "${shot[$name]}" ]] && continue
    shot[$name]=1
    # The Stage lies behind other apps, so it is photographed by its window number. So are the settings.
    if [[ "$1" == *stage || "$1" == settings || "$1" == welcome* ]]; then
      screencapture -x -o -l $(grep '^WINDOW' $LOG | tail -1 | cut -d' ' -f2) "$OUT/$([[ "$1" == lock-stage ]] && echo lock || echo ${1/#*stage/stage})-${name// /-}.png"; continue
    fi
    # The tray lies on the right of the screen, and the Transform window hangs below the notch.
    if [[ "$1" == files ]]; then
      take $(case "$name" in tray*) echo 1480,100,320,360;; menu*) echo 560,0,900,760;; transform*) echo 600,0,600,690;; *) echo 580,0,640,290;; esac) "$OUT/files-${name// /-}.png"; continue
    fi
    # These two are about the whole screen.
    if [[ "$1" == arrival || "$1" == player ]]; then if [[ -n "$FILM" ]]; then take 0,0,1800,1169 "$OUT/$1-${name// /-}.png"; else screencapture -x "$OUT/$1-${name// /-}.png"; fi; continue; fi
    take 580,0,640,$(case "$1" in shelf) echo 300;; tools|widgets|first|notices|chat) echo 440;; *) echo 190;; esac) "$OUT/${name// /-}.png"
  done
  grep '^RUN' $LOG | while read -r _ mode seconds; do
    [[ -n "${shot[run-$mode]}" ]] && continue
    shot[run-$mode]=1
    open -n $OTHER --args $mode $seconds
  done
  grep -qE '^(DONE|FAIL no )' $LOG && break
  pgrep -f "$APP/Contents/MacOS/Pinchkin" >/dev/null && seen=1 || { [[ -n "$seen" ]] && { echo "FAIL the app exited early"; break; } }
  sleep 0.1
done
if [[ "$1" == stage && -n "$before" ]]; then
  [[ "$before" == "$(shasum "$WALLPAPER")" ]] && echo "PASS wallpaper settings unchanged" >>$LOG || echo "FAIL wallpaper settings changed" >>$LOG
fi
grep -vE '^(SHOT|RUN)' $LOG
PID=$(pgrep -f "$APP/Contents/MacOS/Pinchkin")
[[ -n "$PID" ]] && kill -TERM $PID
! grep -q '^FAIL' $LOG && grep -q '^DONE' $LOG
