#!/bin/sh
# Phase C's gate (PLAN.md): during a 5-task batch, remove a busy worker,
# add a new one, cut the network for 2 minutes and hit a quota; every task
# still ends done or failed with a reason, none lost and none run twice.
# Workers are the fake command-code (the network cut and the quota hit are
# simulated inside it); everything else is the real agentNet. Takes about
# 4 minutes, so it isn't part of make test. macOS only.
cd "$(dirname "$0")/../.." || exit 1
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-gate.XXXXXX")
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
export AGENTNET_RETRY_BASE_MS=15000
trap '"$bin" down > /dev/null 2>&1; rm -rf "$tmp"' EXIT
db() { sqlite3 "$AGENTNET_HOME/agentnet.db" "$1"; }
state() { db "SELECT state FROM tasks WHERE id = $1"; }
now() { date -u +%H:%M:%S; }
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
for w in w1 w2 w3; do mkworker $w; done
touch "$AGENTNET_HOME/boxes/w2/quota-now"
"$bin" task "fake:halfway first" --repo "$repo" --worker w1 > /dev/null
for i in 2 3 4 5; do "$bin" task "fake:netsens task $i" --repo "$repo" > /dev/null; done
echo "$(now) queued 5 tasks on w1, w2, w3"
"$bin" up --no-boss > /dev/null
wait_for 20 '[ "$(state 1)" = running ]' && sleep 1
echo "$(now) removing w1 while it runs task 1: $("$bin" rm w1 2>&1)"
mkworker w4; echo "$(now) added w4"
for w in w2 w3 w4; do touch "$AGENTNET_HOME/boxes/$w/net-off"; done
echo "$(now) network cut for every worker"
sleep 120
for w in w2 w3 w4; do rm -f "$AGENTNET_HOME/boxes/$w/net-off"; done
echo "$(now) network back"
wait_for 420 '[ "$(db "SELECT count(*) FROM tasks WHERE state IN (\"done\", \"failed\")")" = 5 ]'
echo "$(now) every task finished"
"$bin" down > /dev/null
echo
echo "tasks:"; db "SELECT id, state, worker, attempts, substr(replace(result, char(10), ' '), 1, 60) FROM tasks ORDER BY id"
echo; echo "events per task:"; db "SELECT task_id, group_concat(kind, ' > ') FROM (SELECT task_id, kind FROM events WHERE task_id > 0 ORDER BY id) GROUP BY task_id"
echo; echo "worker events:"; db "SELECT kind, worker, detail FROM events WHERE task_id = 0"
fail=0
[ "$(db "SELECT count(*) FROM tasks")" = 5 ] && echo "PASS gate: 5 tasks, none lost" || { echo "FAIL gate: task count"; fail=1; }
[ "$(db "SELECT count(*) FROM tasks WHERE state IN ('done', 'failed')")" = 5 ] && echo "PASS gate: every task ended done or failed" || { echo "FAIL gate: unfinished tasks"; fail=1; }
[ "$(db "SELECT count(*) FROM tasks WHERE state = 'failed' AND result = ''")" = 0 ] && echo "PASS gate: every failure says why" || { echo "FAIL gate: a failure without a reason"; fail=1; }
twice=$(db "SELECT count(*) FROM (SELECT task_id FROM events WHERE kind IN ('done', 'failed') AND task_id > 0 GROUP BY task_id HAVING count(*) > 1)")
[ "$twice" = 0 ] && echo "PASS gate: none finished twice" || { echo "FAIL gate: $twice task(s) finished twice"; fail=1; }
# never two runs of one task at once: every 'running' is closed (requeued or finished) before the next
overlap=$(db "SELECT count(*) FROM (SELECT task_id, kind, LAG(kind) OVER (PARTITION BY task_id ORDER BY id) AS prev FROM events WHERE task_id > 0) WHERE kind = 'running' AND prev = 'running'")
[ "$overlap" = 0 ] && echo "PASS gate: no task ran twice at once" || { echo "FAIL gate: $overlap overlapping run(s)"; fail=1; }
grep -q 'task 1 continued\|task 1 started on' "$AGENTNET_HOME/service.log" && db "SELECT worker FROM tasks WHERE id = 1" | grep -qv '^w1$' && echo "PASS gate: the removed worker's task was finished by another worker" || { echo "FAIL gate: task 1"; fail=1; }
db "SELECT count(*) FROM events WHERE kind = 'worker-down'" | grep -q '^[1-9]' && echo "PASS gate: the quota hit paused a worker" || { echo "FAIL gate: no quota pause"; fail=1; }
exit $fail
