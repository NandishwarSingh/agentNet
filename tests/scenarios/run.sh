#!/bin/sh
# Runs every tests/scenarios/*.sh (other than this one).
cd "$(dirname "$0")/../.." || exit 1
fail=0
for s in tests/scenarios/*.sh; do
    [ "$(basename "$s")" = run.sh ] && continue
    sh "$s" || fail=1
done
exit $fail
