#!/bin/sh
# Runs every scenario: the ones that listen on fixed test ports one after
# another, the rest four at a time next to them (each has its own state).
cd "$(dirname "$0")/../.." || exit 1
ports="sandbox security workers checks session"
(rc=0; for t in $ports; do sh "tests/scenarios/$t.sh" || rc=1; done; exit $rc) &
pid=$!
fail=0
ls tests/scenarios/*.sh | grep -vE '/(run|sandbox|security|workers|checks|session)\.sh$' | xargs -n 1 -P 4 sh || fail=1
wait $pid || fail=1
exit $fail
