#!/bin/sh
# Runs every regression test, four at a time; each has its own state folder.
cd "$(dirname "$0")/../.." || exit 1
ls tests/regressions/*.sh | grep -v -e '/run.sh$' -e '/lib.sh$' | xargs -n 1 -P 4 sh
