#!/bin/zsh
# Runs every package's tests in parallel. Exits non-zero if any package fails.
cd "${0:A:h:h}/Packages" || exit 1
logs=$(mktemp -d)
packages=(*/Package.swift(:h))
for m in $packages; do
  ( cd $m; swift test > $logs/$m.log 2>&1; echo $? > $logs/$m.status ) &
done
wait
failed=0
for m in $packages; do
  if [[ "$(cat $logs/$m.status)" == 0 ]]; then echo "PASS $m: $(grep -E 'Test run with' $logs/$m.log | sed 's/^[^T]*//')"
  else failed=1; echo "FAIL $m"; grep -E "error:|✘|Fatal" $logs/$m.log | head -40; fi
  grep -E "warning:" $logs/$m.log | sort -u | head -10
done
rm -r $logs
exit $failed
