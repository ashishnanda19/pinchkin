#!/bin/zsh
# Compares the position that the app shows with the one Music itself reports, for up to four minutes of one song.
# Plays the song in the real Music app if it is paused, and puts it back afterwards: ask whoever uses the Mac first.
# Usage: drift.sh   Set APP to test another build. macOS may ask once whether the terminal may control Music.
cd "${0:A:h:h}" || exit 1
OUT=$(mktemp -d -t pinchkin-drift)
scripts/probe.sh music-drift >$OUT/ours & PROBE=$!
# Each reading carries the time before and after the question, because an answer takes a moment.
osascript -l JavaScript >/dev/null 2>$OUT/music <<'JS' &
const music = Application("Music")
for (;;) {
  const before = Date.now(), position = music.playerPosition(), after = Date.now()
  console.log(`${before / 1000} ${after / 1000} ${position}`)
  delay(0.5)
}
JS
READER=$!
wait $PROBE; result=$?
kill $READER 2>/dev/null
grep -v '^POS' $OUT/ours
python3 - $OUT/ours $OUT/music <<'PY' || result=1
import sys, statistics
ours = [tuple(map(float, l.split()[1:])) for l in open(sys.argv[1]) if l.startswith("POS")]
music = [tuple(map(float, l.split())) for l in open(sys.argv[2]) if len(l.split()) == 3 and l[0].isdigit()]
rows = []
for now, shown, measured in ours:
    near = min(music, key=lambda m: abs((m[0] + m[1]) / 2 - now), default=None)
    if near and near[1] - near[0] < 0.1 and abs((near[0] + near[1]) / 2 - now) < 1:
        rows.append((now, shown - (near[2] + now - (near[0] + near[1]) / 2), measured))
if len(rows) < 20: sys.exit(f"FAIL only {len(rows)} comparisons, {len(ours)} positions of ours and {len(music)} of Music")
start = rows[0][0]
for part in range(0, int(rows[-1][0] - start) + 1, 30):
    values = [d for t, d, _ in rows if part <= t - start < part + 30]
    if values: print(f"INFO {part:3} to {part + 30:3} s: we are {statistics.median(values):+.3f} s, between {min(values):+.3f} and {max(values):+.3f}")
print(f"INFO {len(rows)} comparisons in {rows[-1][0] - start:.0f} s, the player corrected our position {len({m for *_, m in rows}) - 1} times")
worst = max(abs(d) for _, d, _ in rows)
print(f"{'PASS' if worst < 0.5 else 'FAIL'} largest difference {worst:.3f} s (limit 0.5 s)")
sys.exit(worst >= 0.5)
PY
rm -r "$OUT"
exit $result
