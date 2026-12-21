#!/bin/sh
# Runs every tests/bugs/*.sh (other than this one and lib.sh). These prove
# defects found in review and fail until each one is fixed.
cd "$(dirname "$0")/../.." || exit 1
fail=0
for s in tests/bugs/*.sh; do
    case "$(basename "$s")" in run.sh|lib.sh) continue ;; esac
    sh "$s" || fail=1
done
exit $fail
