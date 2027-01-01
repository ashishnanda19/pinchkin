#!/bin/zsh
# Fetches mediaremote-adapter at the pinned commit, builds it, and puts what the app bundles into Vendor/.
# Only needed when the pinned commit changes: the results are committed. Needs CMake and network access.
set -euo pipefail
COMMIT=9e9dcbe4f05e322a35e818c256b3e960c3a74f28
ROOT="${0:A:h:h}"; SRC="$ROOT/DerivedData/adapter-src"; OUT="$ROOT/Vendor/mediaremote-adapter"
[[ -d "$SRC/.git" ]] || { mkdir -p "$SRC:h"; git clone -q https://github.com/ungive/mediaremote-adapter.git "$SRC" }
git -C "$SRC" checkout -q "$COMMIT"
[[ "$(git -C "$SRC" rev-parse HEAD)" == "$COMMIT" && -z "$(git -C "$SRC" status --porcelain --untracked-files=no)" ]]
cmake -S "$SRC" -B "$SRC/build" -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=27.0 >/dev/null
cmake --build "$SRC/build" >/dev/null
mkdir -p "$OUT"
ditto "$SRC/build/MediaRemoteAdapter.framework" "$OUT/MediaRemoteAdapter.framework"
cp "$SRC/build/MediaRemoteAdapterTestClient" "$SRC/bin/mediaremote-adapter.pl" "$OUT/"
cp "$SRC/LICENSE" "$OUT/mediaremote-adapter-LICENSE.txt"
echo "$COMMIT" > "$OUT/COMMIT"
