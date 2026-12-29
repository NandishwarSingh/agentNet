#!/bin/sh
# Failures handled without the boss (PLAN.md C2): a dropped connection is
# retried with a growing delay, one that never comes back fails after 5
# tries, a usage limit pauses that worker and another finishes the task, a
# crashed run is restarted, and a paused worker comes back. macOS only.
cd "$(dirname "$0")/../.." || exit 1
if [ "$(uname -s)" != "Darwin" ]; then echo "SKIP scenario/failures (needs macOS)"; exit 0; fi
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
export AGENTNET_RETRY_BASE_MS=300
trap '"$bin" down > /dev/null 2>&1; rm -rf "$tmp"' EXIT
fail=0
ok() { echo "PASS failures: $1"; }
no() { echo "FAIL failures: $1"; [ -f "$AGENTNET_HOME/service.log" ] && sed 's/^/  log: /' "$AGENTNET_HOME/service.log" | tail -5; fail=1; }
db() { sqlite3 "$AGENTNET_HOME/agentnet.db" "$1"; }
state() { db "SELECT state FROM tasks WHERE id = $1"; }
wstate() { db "SELECT state FROM workers WHERE name = '$1'"; }
wait_for() { i=0; while [ $i -lt $(( $1 * 10 )) ]; do if eval "$2"; then return 0; fi; sleep 0.1; i=$((i + 1)); done; return 1; }
mkworker() {
    "$bin" add "$1" --no-login > /dev/null
    h="$AGENTNET_HOME/boxes/$1"
    mkdir -p "$h/fixtures"; cp tests/fixtures/command-code/*.ndjson "$h/fixtures/"
    cp tests/fixtures/command-code/fake-command-code "$h/.local/bin/command-code"
    db "UPDATE workers SET state = 'ready' WHERE name = '$1'"
}
at=@; repo="$tmp/repo"; git init -q "$repo"; echo "start" > "$repo/README.md"
git -C "$repo" add -A; git -C "$repo" -c user.name=t -c user.email="t${at}example.invalid" commit -q -m one
mkworker w1
"$bin" events --since 0 > "$tmp/events" 2>&1 &
follower=$!
trap 'kill $follower 2>/dev/null; "$bin" down > /dev/null 2>&1; rm -rf "$tmp"' EXIT
"$bin" up --no-boss > /dev/null

"$bin" task "fake:flaky" --repo "$repo" --worker w1 > /dev/null      # 1
wait_for 30 '[ "$(state 1)" = done ]' && ok "a flaky connection: done in the end" || no "flaky task: $(state 1)"
[ "$(db "SELECT attempts FROM tasks WHERE id = 1")" = 2 ] && ok "after two retried attempts" || no "attempts $(db "SELECT attempts FROM tasks WHERE id = 1")"
grep -q 'task 1 on w1: the connection to the model dropped; trying again in 0 s' "$AGENTNET_HOME/service.log" && ok "each retry is logged" || no "retry log"
grep 'task 1' "$tmp/events" | grep -qv "is done but wasn't checked" && no "the boss heard about a retried hiccup" || ok "the boss isn't bothered by a retried hiccup"
[ "$(db "SELECT group_concat(kind, ',') FROM (SELECT kind FROM runs WHERE task_id = 1 ORDER BY id)")" = "connection,connection,ok" ] && ok "each run is recorded with how it ended" || no "runs: $(db "SELECT group_concat(kind) FROM runs WHERE task_id = 1")"
[ "$(db "SELECT sum(tokens_in) FROM runs WHERE task_id = 1")" = 15490 ] && ok "and its token counts" || no "run tokens $(db "SELECT sum(tokens_in) FROM runs WHERE task_id = 1")"

"$bin" task "fake:netdown" --repo "$repo" --worker w1 > /dev/null    # 2
wait_for 40 '[ "$(state 2)" = failed ]' && ok "a connection that never comes back: failed" || no "netdown: $(state 2)"
db "SELECT result FROM tasks WHERE id = 2" | grep -q '^gave up after 5 tries (connection): Error: Unable to connect to the API' && ok "after 5 tries, saying why" || no "netdown result"
wait_for 3 'grep -q "task 2 (w1) failed: gave up after 5 tries (connection)" "$tmp/events"' && ok "and the boss hears about it" || no "netdown event"

mkworker w2
"$bin" task "fake:quota" --repo "$repo" --worker w1 > /dev/null      # 3, pinned to w1 first
wait_for 20 '[ "$(wstate w1)" = paused ]' && ok "a usage limit pauses the worker" || no "w1 not paused"
until=$(db "SELECT paused_until FROM workers WHERE name = 'w1'"); now=$(python3 -c 'import time; print(int(time.time()*1000))')
[ $(( (until - now) / 1000 )) -ge 100 ] && [ $(( (until - now) / 1000 )) -le 125 ] && ok "until its reset time (2 minutes)" || no "paused for $(( (until - now) / 1000 )) s"
wait_for 3 'grep -q "worker w1 is down: paused until .*Usage limit reached" "$tmp/events"' && ok "the boss hears a worker went down" || no "worker-down event"
[ "$(state 3)" = queued ] && ok "its task went back to the queue" || no "task 3 state $(state 3)"
db "UPDATE tasks SET want_worker = '' WHERE id = 3"
wait_for 15 '[ "$(state 3)" = done ]' && [ "$(db "SELECT worker FROM tasks WHERE id = 3")" = w2 ] && ok "and another worker finished it" || no "task 3 on w2: $(state 3) $(db "SELECT worker FROM tasks WHERE id = 3")"
db "UPDATE workers SET paused_until = 1 WHERE name = 'w1'"
wait_for 5 '[ "$(wstate w1)" = ready ]' && ok "a paused worker is ready again when its time is up" || no "unpause"

"$bin" task "fake:crashonce" --repo "$repo" --worker w1 > /dev/null  # 4
wait_for 20 '[ "$(state 4)" = done ]' && [ "$(db "SELECT attempts FROM tasks WHERE id = 4")" = 1 ] && ok "a crashed run is restarted and finishes" || no "crash: $(state 4) attempts $(db "SELECT attempts FROM tasks WHERE id = 4")"
grep -q 'task 4 on w1: the run crashed (exit 137)' "$AGENTNET_HOME/service.log" && ok "the crash is logged with its exit code" || no "crash log"
# a line that drops again and again, with work done in between
"$bin" task "fake:choppy" --repo "$repo" --worker w1 > /dev/null
choppy=$(db "SELECT max(id) FROM tasks"); h1="$AGENTNET_HOME/boxes/w1"
wait_for 40 '[ "$(state $choppy)" = done ]' && [ "$(db "SELECT attempts FROM tasks WHERE id = $choppy")" = 7 ] && ok "a run that got somewhere before the line dropped isn't counted against the task" || no "choppy: $(state $choppy) $(db "SELECT attempts, result FROM tasks WHERE id = $choppy")"
session=$(tail -1 "$h1/fixtures/netdown.ndjson" | sed 's/.*"sessionId":"\([^"]*\)".*/\1/')
[ "$(grep -c '' "$h1/choppy-log")" = 8 ] && [ "$(sed 1d "$h1/choppy-log" | grep -c -- "^dropped --resume $session")" = 7 ] && ok "and goes on with the same conversation each time" || no "conversations: $(cat "$h1/choppy-log")"
rm -f "$h1/choppy-count" "$h1/choppy-log"; echo 5 > "$h1/choppy-count"; touch "$h1/forgets"
"$bin" task "fake:choppy" --repo "$repo" --worker w1 > /dev/null; lost=$((choppy + 1))
wait_for 40 '[ "$(state $lost)" = done ]' && [ "$(sort -u "$h1/choppy-log" | tr -d ' ')" = choppy ] && ok "a conversation that can't be continued: a fresh run goes on from its files" || no "lost: $(state $lost) $(db "SELECT result FROM tasks WHERE id = $lost") $(cat "$h1/choppy-log")"
rm -f "$h1/forgets"
"$bin" down > /dev/null
exit $fail
