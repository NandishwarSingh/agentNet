#!/bin/sh
# Cancelling a running task (agentNet cancel or the boss's task_cancel)
# only changes its row: the service never looks, so the worker keeps
# working on it, and keeps its slot, until the run ends by itself.
name=cancel
. "$(dirname "$0")/lib.sh"
worker w1 <<'CC'
#!/bin/sh
case "$2" in
  *long*) echo $$ > "$HOME/long.pid"; sleep 30 ;;
esac
cat "$HOME/fixtures/simple.ndjson"
CC
h=$(home_of w1)
extra_cleanup() { [ -f "$h/long.pid" ] && kill "$(cat "$h/long.pid")" 2>/dev/null; }
db "UPDATE workers SET state = 'ready'"
make_repo "$tmp/repo"
"$bin" task "long" --repo "$tmp/repo" --worker w1 > /dev/null
"$bin" up --no-boss > /dev/null
wait_for 20 '[ -s "$h/long.pid" ]' || no "task 1 never started"
"$bin" cancel 1 > /dev/null
"$bin" task "the next task" --repo "$tmp/repo" --worker w1 > /dev/null
pid=$(cat "$h/long.pid")
wait_for 10 '! kill -0 "$pid" 2>/dev/null' && ok "cancelling a running task stops its run" || no "10 s after task 1 was cancelled its run (pid $pid) is still going"
wait_for 10 '[ "$(state 2)" = done ]' && ok "and the worker moves on" || no "the worker is still busy with the cancelled task; task 2 is $(state 2)"
exit $fail
