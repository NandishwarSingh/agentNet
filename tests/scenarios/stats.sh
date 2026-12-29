#!/bin/sh
# agentNet stats (PLAN.md D1): tokens, turns, time and retries per task and
# per worker, from the runs table, for the last N hours. The rows are made
# with sqlite3, so no sandbox is needed and this runs on Linux too.
cd "$(dirname "$0")/../.." || exit 1
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
fail=0
ok() { echo "PASS stats: $1"; }
no() { echo "FAIL stats: $1"; sed 's/^/  /' "$tmp/out" | head -12; fail=1; }
run() { "$bin" "$@" > "$tmp/out" 2>&1; }
db() { sqlite3 "$AGENTNET_HOME/agentnet.db" "$1"; }
"$bin" tasks > /dev/null   # makes the database

now="CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)"
task() { db "INSERT INTO tasks (id, repo, base, instructions, state, verify, created_at) VALUES ($1, '/repo', 'abc123', 'task $1', '$2', '$3', 0)"; }
# run <task> <worker> <kind> <minutes ago> <turns> <tool calls> <tokens in> <tokens out> <cache reads> <ms>
runrow() { db "INSERT INTO runs (task_id, worker, started_at, finished_at, outcome, kind, turns, tool_calls, tokens_in, tokens_out, cache_read, duration_ms) VALUES ($1, '$2', $now - $4 * 60000 - ${10}, $now - $4 * 60000, '$3', '$3', $5, $6, $7, $8, $9, ${10})"; }

run stats && grep -qx 'no runs in the last 24 hours' "$tmp/out" && ok "no runs yet" || no "no runs yet"
task 5 done "passed: make test"
runrow 5 w1 ok 1800 20 40 50000 4000 100000 600000
run stats && grep -qx 'no runs in the last 24 hours' "$tmp/out" && ok "a run 30 hours ago is outside the day" || no "old run counted"

task 1 done "passed: make test"
task 2 failed "failed: make test exited 1
FAIL x"
task 3 done "skipped: the task has no test command"
task 4 queued ""
runrow 1 w1 ok 60 10 25 12000 800 40000 65000
runrow 2 w1 connection 360 3 4 2000 100 5000 30000
runrow 2 w2 crash 300 2 1 1500 50 0 12500
runrow 2 w2 failed 240 8 15 9000 700 30000 200000
runrow 3 w2 ok 120 5 9 4000 300 10000 45000
runrow 4 w1 quota 180 1 0 500 20 0 4000
runrow 4 w2 removed 30 4 6 3000 250 8000 60000
runrow 4 w1 stopped 10 2 2 800 40 1000 9000

run stats; code=$?
[ "$code" = 0 ] && grep -qx 'runs that finished in the last 24 hours' "$tmp/out" && ok "exits 0 and names the window" || no "header (exit $code)"
grep -qE '^TASK +STATE +CHECK +WORKERS +RUNS +RETRIES +TURNS +TOOL-CALLS +TOKENS-IN +TOKENS-OUT +CACHE-READ +TIME$' "$tmp/out" && ok "task columns" || no "task columns"
grep -qE '^1 +done +passed +w1 +1 +0 +10 +25 +12000 +800 +40000 +1:05$' "$tmp/out" && ok "a task done in one run" || no "task 1"
grep -qE '^2 +failed +failed +w1,w2 +3 +2 +13 +20 +12500 +850 +35000 +4:03$' "$tmp/out" && ok "a task retried after a dropped connection and a crash, on two workers" || no "task 2"
grep -qE '^3 +done +skipped +w2 +1 +0 +5 +9 +4000 +300 +10000 +45s$' "$tmp/out" && ok "a task whose check was skipped" || no "task 3"
grep -qE '^4 +queued +- +w1,w2 +3 +0 +7 +8 +4300 +310 +9000 +1:13$' "$tmp/out" && ok "quota, removed and stopped aren't retries; unchecked shows -" || no "task 4"
grep -q '^5 ' "$tmp/out" && no "task 5 is outside the window" || ok "task 5 is outside the window"
grep -qE '^WORKER +RUNS +TASKS +TOKENS-IN +TOKENS-OUT +TIME +OK +FAILED +CONNECTION +QUOTA +MODEL +CRASH +TIMEOUT +STALLED +REMOVED +STOPPED +CANCELLED$' "$tmp/out" && ok "worker columns" || no "worker columns"
grep -qE '^w1 +4 +3 +15300 +960 +1:48 +1 +0 +1 +1 +0 +0 +0 +0 +0 +1 +0$' "$tmp/out" && ok "w1's runs, tasks, tokens, time and ends" || no "w1"
grep -qE '^w2 +4 +3 +17500 +1300 +5:18 +1 +1 +0 +0 +0 +1 +0 +0 +1 +0 +0$' "$tmp/out" && ok "w2's runs, tasks, tokens, time and ends" || no "w2"
grep -qx 'total: 8 runs on 4 tasks by 2 workers, 2 retries, 35 turns, 62 tool calls, 32800 tokens in, 2260 tokens out, 94000 cache reads, run time 7:06' "$tmp/out" && ok "totals" || no "totals"

run stats --hours 48 && grep -qE '^5 +done +passed +w1 +1 +0 +20 +40 +50000 +4000 +100000 +10:00$' "$tmp/out" && grep -q '^total: 9 runs on 5 tasks by 2 workers, ' "$tmp/out" && grep -qE '^w1 +5 +4 ' "$tmp/out" && ok "--hours 48 takes in the older run" || no "--hours 48"
run stats --hours 1 && grep -qx 'runs that finished in the last 1 hour' "$tmp/out" && grep -qE '^4 +queued +- +w2,w1 +2 ' "$tmp/out" && ! grep -q '^1 ' "$tmp/out" && grep -q '^total: 2 runs on 1 task by 2 workers, 0 retries, ' "$tmp/out" && ok "--hours 1" || no "--hours 1"

for bad in 0 -3 abc 1.5 87601 ""; do
    run stats --hours "$bad"; code=$?
    [ "$code" = 2 ] && grep -q 'agentNet: stats: --hours takes a whole number from 1 to 87600' "$tmp/out" && grep -q '^usage:' "$tmp/out" && ok "--hours '$bad' is a usage error" || no "--hours '$bad' (exit $code)"
done
for args in "--hours" "--days 2" "24"; do
    # shellcheck disable=SC2086
    run stats $args; code=$?
    [ "$code" = 2 ] && grep -q 'agentNet: stats \[--hours N\]' "$tmp/out" && ok "stats $args is a usage error" || no "stats $args (exit $code)"
done
run help && grep -q '^  stats \[--hours N\] ' "$tmp/out" && ok "in the usage text" || no "usage text"
exit $fail
