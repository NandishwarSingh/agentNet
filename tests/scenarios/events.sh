#!/bin/sh
# agentNet events (PLAN.md B6): a line for each event that needs the boss,
# nothing for the rest, nothing while idle, and new lines show up within
# about a second. No sandbox involved, so this runs on Linux too.
cd "$(dirname "$0")/../.." || exit 1
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
follower=""
trap 'if [ -n "$follower" ]; then kill "$follower" 2>/dev/null; wait "$follower" 2>/dev/null; fi; rm -rf "$tmp"' EXIT
fail=0
ok() { echo "PASS events: $1"; }
no() { echo "FAIL events: $1"; sed 's/^/  out: /' "$tmp/out" | head -8; fail=1; }
"$bin" tasks > /dev/null   # makes the database
ev() { sqlite3 "$AGENTNET_HOME/agentnet.db" "INSERT INTO events (at, kind, task_id, worker, detail) VALUES (1797900000000, '$1', $2, '$3', '$4')"; }
ev queued 1 "" ""   # history from before the follower starts
ev verified 1 "" "passed: make test"

"$bin" events > "$tmp/out" &
follower=$!
sleep 2
[ ! -s "$tmp/out" ] && ok "starts quiet: only what happens from now on" || no "printed history"
ev queued 2 "" ""
ev running 2 w1 ""
ev done 2 w1 "done, 1 turns"
sleep 2.5
[ ! -s "$tmp/out" ] && ok "queued, running and done print nothing" || no "quiet kinds printed"
ev verified 2 "" "passed: make test"
ev verify-failed 3 "" "failed: make test exited 2
FAIL readme_has_good"
ev verify-skipped 4 "" "skipped: the task has no test command"
ev verify-unsure 8 "" "couldn''t check: make test needs something the check''s sandbox refuses, and fails the same way without the changes
bind: operation not permitted"
ev failed 5 w2 "max-turns (exit 8): Reached maximum"
ev needs-input 6 w1 "which file did you mean?"
ev worker-down 0 w2 "Command Code is not logged in"
ev worker-free 0 w1 ""
ev cancelled 7 "" "cancelled by the boss"
sleep 2.5
[ "$(wc -l < "$tmp/out" | tr -d ' ')" = 8 ] && ok "eight lines for eight boss events, none for cancelled" || no "line count $(wc -l < "$tmp/out")"
grep -q 'task 2 passed its check' "$tmp/out" && ok "passed check" || no "passed check"
grep -q 'task 3 failed its check: make test exited 2$' "$tmp/out" && ok "failed check, first line only" || no "failed check"
grep -q "task 4 is done but wasn't checked: the task has no test command" "$tmp/out" && ok "unchecked" || no "skipped"
grep -q "task 8 couldn't be checked: make test needs something the check's sandbox refuses, and fails the same way without the changes$" "$tmp/out" && ok "couldn't be checked, first line only" || no "unsure"
grep -q 'task 5 (w2) failed: max-turns (exit 8): Reached maximum' "$tmp/out" && ok "task failed" || no "failed"
grep -q 'task 6 (w1) needs an answer: which file did you mean?' "$tmp/out" && ok "needs input" || no "needs input"
grep -q "worker w2 is down: Command Code is not logged in" "$tmp/out" && ok "worker down" || no "worker down"
grep -q '^2026-12-22T00:40:00.000Z worker w1 is free: nothing is queued for it$' "$tmp/out" && ok "worker free" || no "worker free"
first=$(head -1 "$tmp/out"); [ "${first%% *}" = "2026-12-22T00:40:00.000Z" ] && ok "lines start with the event's UTC time" || no "time: $first"
"$bin" events --since 0 --once > "$tmp/out2"
[ "$(wc -l < "$tmp/out2" | tr -d ' ')" = 9 ] && ok "--since 0 --once prints the history and exits" || { cp "$tmp/out2" "$tmp/out"; no "--once count"; }
exit $fail
