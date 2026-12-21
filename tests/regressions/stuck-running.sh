#!/bin/sh
# When the service can't record how a run ended (here the database is
# locked past the 5 s busy timeout as the run ends: recording the run and moving the task each wait 5 s and give up; a full disk would do
# the same), it logs the error and forgets the run. The task stays
# 'running' on a worker that's idle, until the service restarts, and the
# boss never hears about it.
name=stuck-running
. "$(dirname "$0")/lib.sh"
worker w1 <<'CC'
#!/bin/sh
touch "$HOME/started"; sleep 2; cat "$HOME/fixtures/simple.ndjson"
CC
h=$(home_of w1)
db "UPDATE workers SET state = 'ready'"
make_repo "$tmp/repo"
"$bin" task "simple" --repo "$tmp/repo" > /dev/null
"$bin" up --no-boss > /dev/null
wait_for 20 '[ -e "$h/started" ]' || no "task 1 never started"
# another process holds the write lock for 30 s (every write the service tries meanwhile waits 5 s first) while the run ends
python3 -I -c '
import sqlite3, sys, time
db = sqlite3.connect(sys.argv[1], isolation_level=None)
db.execute("BEGIN IMMEDIATE"); time.sleep(30); db.execute("COMMIT")
' "$AGENTNET_HOME/agentnet.db"
wait_for 15 '[ "$(state 1)" != running ]' && ok "a run whose end couldn't be recorded at first is recorded later" || no "task 1 is still 'running' though its run ended long ago: $(grep 'task 1' "$AGENTNET_HOME/service.log" | tail -1 | cut -d' ' -f2-)"
exit $fail
