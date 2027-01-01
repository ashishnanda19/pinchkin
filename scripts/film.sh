#!/bin/zsh
# Films a scene for the README: film.sh stage|music|airdrop|files FOLDER OUT.mp4 [X,Y,W,H] [SCALE]
# Only the app is in the film, nothing else that is on the screen. Nothing is played aloud.
# FOLDER holds `ground.jpg` for the background, `pictures/`, and for `stage` and `music` a `song.json` (title, artist, album, duration, start in seconds) with `cover.jpg`.
# Needs the Screen Recording permission for the terminal, and a build with the probes. Set APP to choose the build.
# For the README, twice as many pixels as points shown, and AVIF: animated WebP turns dark soft light into blocks.
#   ffmpeg -i OUT.mp4 -an -vf "fps=30,scale=1720:-2:flags=lanczos,format=yuv420p10le" -c:v libsvtav1 -preset 4 -crf 15 -g 300 -loop 0 docs/images/stage.avif
cd "${0:A:h:h}" || exit 1
APP=${APP:-$PWD/DerivedData/Build/Products/Debug/Pinchkin.app}
scene=$1; area=${4:-0,0,1800,1169}; scale=${5:-1}
[[ -d "$2" && -n "$3" ]] || { sed -n 2,5p $0; exit 1; }
pgrep -f "$APP" >/dev/null && { echo "this build is already running; quit it first"; exit 1; }
# The app gets a copy in a temporary folder: opening a file on the Desktop makes macOS ask for permission and wait.
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cp -R "$2/" $work/film; log=$work/log; : >$log; rm -f "$3"
swiftc -swift-version 5 -parse-as-library -o $work/capture scripts/film/main.swift || exit 1
scripts/sign.sh "$APP" || exit 1
open -n -g --env NOTCH_PROBE_LOG=$log --env NOTCH_PROBE_MODE=film-$scene --env NOTCH_FILM=$work/film "$APP" --args \
  -notch.bendingGlass NO -tools.notices NO -stage.mode $([[ $scene == stage ]] && echo always || echo off)
for _ in {1..100}; do pid=$(pgrep -f "$APP/Contents/MacOS/Pinchkin") && break; sleep 0.05; done
for _ in {1..300}; do grep -qE '^(ROLL|DONE|FAIL)' $log && break; sleep 0.05; done
$work/capture $pid "$3" $area $scale 60 >$work/camera &
for _ in {1..600}; do grep -qE '^(DONE|FAIL)' $log && break; sleep 0.1; done
cat $log; kill -TERM $pid; wait; cat $work/camera
! grep -q '^FAIL' $log $work/camera
