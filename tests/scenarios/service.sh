#!/bin/sh
# The background service (PLAN.md B2): one at a time, one task per worker
# at a time, a clean stop that requeues running tasks, resuming after a
# restart, skipping workers that aren't logged in, and taking over after a
# crashed service. Uses the fake command-code. macOS only.
cd "$(dirname "$0")/../.." || exit 1
if [ "$(uname -s)" != "Darwin" ]; then echo "SKIP scenario/service (needs macOS)"; exit 0; fi
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
trap '"$bin" down > /dev/null 2>&1; rm -rf "$tmp"' EXIT
fail=0
ok() { echo "PASS service: $1"; }
no() { echo "FAIL service: $1"; [ -f "$AGENTNET_HOME/service.log" ] && sed 's/^/  log: /' "$AGENTNET_HOME/service.log" | tail -5; fail=1; }
db() { sqlite3 "$AGENTNET_HOME/agentnet.db" "$1"; }
state() { db "SELECT state FROM tasks WHERE id = $1"; }
wait_for() { # seconds, condition (a shell command)
    i=0; while [ $i -lt $(( $1 * 10 )) ]; do if eval "$2"; then return 0; fi; sleep 0.1; i=$((i + 1)); done; return 1
}
for w in w1 w2 w3; do
    "$bin" add $w --no-login > /dev/null
    h="$AGENTNET_HOME/boxes/$w"
    mkdir -p "$h/fixtures"; cp tests/fixtures/command-code/*.ndjson "$h/fixtures/"
    cp tests/fixtures/command-code/fake-command-code "$h/.local/bin/command-code"
done
db "UPDATE workers SET state = 'ready' WHERE name IN ('w1', 'w2')"   # w3 stays needs-login
at=@; git init -q "$tmp/repo"; git -C "$tmp/repo" -c user.name=t -c user.email="t${at}example.invalid" commit -q --allow-empty -m one
for i in 1 2 3; do "$bin" task "fake:slow task $i" --repo "$tmp/repo" > /dev/null; done
"$bin" task "fake:simple for w3 only" --repo "$tmp/repo" --worker w3 > /dev/null

out=$("$bin" up --no-boss) && echo "$out" | grep -q 'agentNet is running (pid' && ok "up starts it" || no "up starts it"
pid=$(db "SELECT pid FROM service")
"$bin" up --no-boss | grep -q "already running (pid $pid)" && ok "a second up says it's running" || no "second up"
wait_for 20 '[ "$(state 1)$(state 2)$(state 3)" = donedonedone ]' && ok "three tasks done" || no "three tasks done"
[ "$(db "SELECT count(DISTINCT worker) FROM tasks WHERE id <= 3")" = 2 ] && ok "both logged-in workers were used" || no "both workers used"
overlap=0
for w in w1 w2; do
    awk '/^start/{if(open)bad=1; open=1} /^end/{open=0} END{exit bad}' "$AGENTNET_HOME/boxes/$w/runs.log" || overlap=1
done
[ $overlap = 0 ] && ok "never two tasks at once on one worker" || no "overlap"
[ "$(state 4)" = queued ] && ok "a worker that isn't logged in gets nothing" || no "needs-login worker got a task"
db "SELECT result FROM tasks WHERE id = 1" | grep -q 'hello from cc-c' && ok "the result is recorded" || no "result"
[ -s "$AGENTNET_HOME/tasks/1/events.ndjson" ] && ok "each task's event stream is kept" || no "event stream"

"$bin" task "fake:hang forever" --repo "$tmp/repo" > /dev/null
hang=$(db "SELECT max(id) FROM tasks")
wait_for 10 '[ "$(state $hang)" = running ]' && ok "a long task is running" || no "hang running"
"$bin" down | grep -q "stopped agentNet (pid $pid)" && ok "down stops it" || no "down"
[ "$(state $hang)" = queued ] && ok "the running task went back to the queue" || no "requeue on down"
sleep 0.5
if ps -axo command= | grep -F "$AGENTNET_HOME/boxes" | grep -v grep > /dev/null; then no "processes left after down"; else ok "nothing left running after down"; fi
kill -0 "$pid" 2>/dev/null && no "service process still alive" || ok "the service process is gone"
"$bin" down | grep -q "isn't running" && ok "down again says it isn't running" || no "second down"

db "INSERT INTO service (id, pid, started_at) VALUES (1, 999999, 0)"
( "$bin" up --no-boss 2>&1 | cat > "$tmp/up.out"; touch "$tmp/up.done" ) &
wait_for 10 'grep -q "agentNet is running" "$tmp/up.out"' && ok "a dead service's leftover record doesn't block up" || no "stale record"
wait_for 10 '[ -f "$tmp/up.done" ]' && ok "and nothing waits for the service to let go of up's output" || no "up's output is still open"
wait_for 10 '[ "$(state $hang)" = running ]' && ok "the requeued task runs again after a restart" || no "resume after restart"
"$bin" down > /dev/null
exit $fail
