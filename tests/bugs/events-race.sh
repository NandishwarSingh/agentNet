#!/bin/sh
# agentNet events reads a batch, prints it, then jumps to the newest event
# id in a second query: events committed in between (while it prints) are
# never printed. Here another process adds boss events for 10 s.
name=events-race
. "$(dirname "$0")/lib.sh"
"$bin" tasks > /dev/null
"$bin" events --since 0 > "$tmp/out" 2>&1 &
pids="$pids $!"
n=$(python3 -I - "$AGENTNET_HOME/agentnet.db" <<'PY'
import sqlite3, sys, time
db = sqlite3.connect(sys.argv[1], timeout=5, isolation_level=None)
end, n = time.time() + 10, 0
while time.time() < end:
    db.execute("INSERT INTO events (at, kind, task_id, worker, detail) VALUES (1766400000000, 'failed', ?, '', 'x')", (n,))
    n += 1
    time.sleep(0.0002)
print(n)
PY
)
sleep 3
got=$(wc -l < "$tmp/out" | tr -d ' ')
[ "$got" = "$n" ] && ok "every one of $n events was printed" || no "$n boss events were added, agentNet events printed $got"
exit $fail
