#!/bin/sh
# agentNet status and status --watch (PLAN.md D2): the service, the boss,
# each worker with its task and model, the queue and the last finished
# tasks; the watcher shows a change within 2 seconds. Workers are made with
# --no-login and tasks written straight into the database, so no sandbox
# runs and this works on Linux too.
cd "$(dirname "$0")/../.." || exit 1
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
watcher=""
other=""
stop() { [ -n "$1" ] && kill "$1" 2>/dev/null && wait "$1" 2>/dev/null; }
trap 'stop "$watcher"; stop "$other"; rm -rf "$tmp"' EXIT
fail=0
ok() { echo "PASS status: $1"; }
no() { echo "FAIL status: $1"; sed 's/^/  out: /' "$tmp/out" | head -30; fail=1; }
run() { "$bin" "$@" > "$tmp/out" 2>&1; }
db() { sqlite3 "$AGENTNET_HOME/agentnet.db" "$1"; }
now_ms() { sqlite3 :memory: "SELECT CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)"; }
row() { grep -E "$1" "$tmp/out" > /dev/null; }
# the last frame the watcher drew: frames start with ESC[H ESC[2J
last_frame() { tr '\033' '\n' < "$tmp/watch" | awk '/^\[2J/ { buf = "" } { buf = buf $0 "\n" } END { printf "%s", buf }' | sed '1s/^\[2J//' > "$tmp/out"; }

run status && row '^service: not running$' && row '^boss: not running$' && row '^workers: none yet' && row '^queue: empty$' && row '^finished: none yet$' \
    && ok "an empty state says so" || no "empty state"
if run status --bogus; then no "refuses an unknown option"; else [ $? = 2 ] && row 'status \[--watch\]' && ok "an unknown option is bad usage (exit 2)" || no "bad usage"; fi

"$bin" add w1 --no-login > /dev/null
"$bin" add w2 --no-login --model m-fast --effort high > /dev/null
"$bin" add w3 --no-login > /dev/null
"$bin" add w4 --no-login > /dev/null
now=$(now_ms)
db "UPDATE workers SET state = 'ready' WHERE name IN ('w1', 'w4');
    UPDATE workers SET state = 'paused', paused_until = $now + 1800000 WHERE name = 'w3';
    UPDATE workers SET state = 'removing' WHERE name = 'w4'"
esc=$(printf '\033')
put() { db "INSERT INTO tasks (repo, base, instructions, state, created_at, $1) VALUES ('/r', 'abc', '$2', $3)"; }
put "want_worker, not_before" "add a README" "'queued', $now, '', 0"                          # 1
put "want_worker, not_before" "fix the bug in the parser" "'queued', $now, 'w2', $now + 600000"   # 2
put "worker, started_at, model" "port the tests" "'running', $now - 125000, 'w1', $now - 125000, 'm-task'"  # 3
put "worker, finished_at, verify" "old one" "'done', $now, 'w2', $now - 7200000, 'passed: make test'"     # 4
put "worker, finished_at, verify" "passed" "'done', $now, 'w2', $now - 60000, 'passed: make test'"      # 5
put "worker, finished_at" "broke" "'failed', $now, 'w1', $now - 3600000"                                # 6
put "worker, finished_at" "not checked yet" "'done', $now, 'w1', $now - 30000"                          # 7
put "worker, finished_at, verify" "red tests" "'done', $now, 'w2', $now - 90000, 'failed: make test exited 2'"  # 8
put "finished_at" "never ran" "'cancelled', $now, $now - 100000"                                     # 9
put "worker" "which file?" "'needs-input', $now, 'w1'"                                               # 10
put "want_worker" "colour ${esc}[31mred${esc}[0m
second line" "'queued', $now, ''"                                                                    # 11
put "worker, started_at" "left behind" "'running', $now, 'w9', $now - 5000"                          # 12

run status
grep -q "$esc" "$tmp/out" && no "no escape codes without --watch" || ok "no escape codes without --watch, even from task text"
row '^workers: 4 \(1 busy, at most 4 at a time\)$' && ok "worker count, busy count and the limit" || no "workers line"
row '^w1 +ready +3 for 2m 0[5-9]s +m-task$' && ok "a busy worker: its task, how long it has run, the task's model" || no "busy worker"
row '^w2 +needs-login +- +m-fast \(high\)$' && ok "a worker that needs a login, with its model and effort" || no "needs-login worker"
row '^w3 +paused until [0-9: -]+ UTC \(in 29m 5[0-9]s\) +- +default$' && ok "a paused worker says until when" || no "paused worker"
row '^w4 +removing +- +default$' && ok "a worker being removed" || no "removing worker"
row '^w9 +gone +12 for [0-9]s +default$' && ok "a task still running on a worker that's gone" || no "gone worker"
row '^queue: 3 tasks$' && ok "how many are queued" || no "queue count"
row '^1 +any +- +add a README$' && ok "a queued task for any worker" || no "queued for any"
row '^2 +w2 +until [0-9: -]+ UTC \(in 9m 5[0-9]s\) +fix the bug in the parser$' && ok "a pinned task waiting until later" || no "pinned waiting"
row '^11 +any +- +colour \[31mred \[0m second line$' && ok "instructions on one line, control characters dropped" || no "printable instructions"
row '^waiting for an answer: task 10$' && ok "tasks that need an answer" || no "needs-input line"
[ "$(sed -n '/^last finished:$/,$p' "$tmp/out" | grep -cE '^[0-9]+ ')" = 5 ] && ok "five finished tasks" || no "five finished"
sed -n '/^last finished:$/,$p' "$tmp/out" | grep -E '^[0-9]+ ' | awk '{ print $1 }' | tr '\n' ' ' | grep -q '^7 5 8 9 6 $' && ok "newest first, the oldest left out" || no "finished order"
row '^5 +done +passed +w2 +1m 0[0-9]s ago +passed$' && ok "a passed check" || no "passed check"
row '^8 +done +failed +w2 +1m 3[0-9]s ago +red tests$' && ok "a failed check" || no "failed check"
row '^7 +done +pending +w1 ' && ok "a done task not checked yet, service down: pending" || no "pending"
row '^6 +failed +- +w1 +1h 00m ago +broke$' && ok "a failed task has no check" || no "failed task"
row '^9 +cancelled +- +- ' && ok "a task cancelled before it ran" || no "cancelled"

# a live agentNet process stands in for the service and the boss
"$bin" events > /dev/null 2>&1 &
other=$!
sleep 0.3
start=$(TZ=UTC LC_ALL=C ps -o lstart= -p "$other" | sed 's/^ *//; s/ *$//')
db "INSERT INTO service (id, pid, started_at) VALUES (1, $other, $now - 3720000);
    INSERT INTO boss (id, pid, proc_start, started_at) VALUES (1, $other, '$start', $now - 60000)"
run status
row "^service: running \(pid $other\), up 1h 02m$" && ok "a running service: pid and uptime" || no "service running"
row "^boss: running \(pid $other\), up 1m 0[0-9]s$" && ok "a running boss: pid and uptime" || no "boss running"
row '^7 +done +checking +w1 ' && ok "a done task not checked yet, service up: checking" || no "checking"
db "UPDATE boss SET proc_start = 'Mon Jan  1 00:00:00 2001'"
run status && row '^boss: not running$' && ok "a recorded boss pid that's another process isn't the boss" || no "stale boss"

"$bin" status --watch > "$tmp/watch" 2>&1 &
watcher=$!
i=0; while [ $i -lt 30 ] && ! grep -q 'last finished' "$tmp/watch" 2>/dev/null; do sleep 0.1; i=$((i + 1)); done
last_frame
head -c 7 "$tmp/watch" | od -An -c | tr -s ' ' | grep -q '033 \[ H 033 \[ 2 J' && ok "each frame starts by clearing the screen" || no "clear codes"
row '^1 +any +- +add a README$' && row '^w4 +removing ' && ok "the watcher draws the same screen" || no "first frame"

# task 3 finishes and passes, task 1 starts on w1, w4 is gone
t0=$(now_ms)
db "BEGIN; UPDATE tasks SET state = 'done', finished_at = $t0, verify = 'passed: make test' WHERE id = 3;
    UPDATE tasks SET state = 'running', worker = 'w1', started_at = $t0 WHERE id = 1;
    DELETE FROM workers WHERE name = 'w4'; COMMIT"
seen=""
while :; do
    last_frame
    if row '^w1 +ready +1 for [0-9]s +default$' && row '^queue: 2 tasks$' && ! row '^w4 ' && row '^3 +done +passed +w1 +[0-9]s ago +port the tests$'; then
        seen=$(( $(now_ms) - t0 )); break
    fi
    [ $(( $(now_ms) - t0 )) -gt 2000 ] && break
    sleep 0.05
done
[ -n "$seen" ] && ok "the watcher showed the change after $seen ms (within 2 s)" || no "no change within 2 s"
frames=$(tr '\033' '\n' < "$tmp/watch" | grep -c '^\[2J')
sleep 2.2
more=$(tr '\033' '\n' < "$tmp/watch" | grep -c '^\[2J')
[ $((more - frames)) -ge 2 ] && [ $((more - frames)) -le 3 ] && ok "about one frame a second ($((more - frames)) in 2.2 s)" || no "frame rate: $((more - frames)) in 2.2 s"
kill "$watcher"; wait "$watcher" 2>/dev/null
kill -0 "$watcher" 2>/dev/null && no "the watcher stops when killed" || ok "the watcher stops when killed"
watcher=""
exit $fail
