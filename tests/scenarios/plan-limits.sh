#!/bin/sh
# Command Code's plan limits (PLAN.md D14, D15), replaying its real errors:
# a weekly limit pauses the worker until the exact reset time, tasks meant
# for it go to another worker, and a model that isn't in the plan is swapped
# for the next in fallback-models. macOS only.
cd "$(dirname "$0")/../.." || exit 1
if [ "$(uname -s)" != "Darwin" ]; then echo "SKIP scenario/plan-limits (needs macOS)"; exit 0; fi
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
trap '"$bin" down > /dev/null 2>&1; rm -rf "$tmp"' EXIT
fail=0
ok() { echo "PASS plan-limits: $1"; }
no() { echo "FAIL plan-limits: $1"; [ -f "$AGENTNET_HOME/service.log" ] && sed 's/^/  log: /' "$AGENTNET_HOME/service.log" | tail -6; fail=1; }
db() { sqlite3 "$AGENTNET_HOME/agentnet.db" "$1"; }
state() { db "SELECT state FROM tasks WHERE id = $1"; }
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
"$bin" up --no-boss > /dev/null

"$bin" task "fake:weekly" --repo "$repo" --worker w1 > /dev/null     # 1
wait_for 20 '[ "$(db "SELECT state FROM workers")" = paused ]' && ok "a weekly limit pauses the worker" || no "w1 not paused"
until=$(db "SELECT paused_until FROM workers WHERE name = 'w1'"); now=$(python3 -c 'import time; print(int(time.time()*1000))')
s=$(( (until - now) / 1000 )); [ $s -ge 172700 ] && [ $s -le 172802 ] && ok "until the exact reset time, 2 days off" || no "paused for $s s"
sleep 1; [ "$(state 1)" = queued ] && [ "$(db "SELECT want_worker FROM tasks WHERE id = 1")" = w1 ] && ok "with no other worker its task waits for it" || no "task 1: $(state 1)"
mkworker w2
wait_for 20 '[ "$(state 1)" = done ]' && [ "$(db "SELECT worker FROM tasks WHERE id = 1")" = w2 ] && ok "a task meant for it goes to another worker" || no "task 1 on w2: $(state 1)"

"$bin" task "fake:planned" --repo "$repo" --model big > /dev/null    # 2
wait_for 20 '[ "$(state 2)" = failed ]' && ok "no fallback: the task fails once each model was refused" || no "task 2: $(state 2)"
db "SELECT result FROM tasks WHERE id = 2" | grep -q '^no model left to try.*MODEL_NOT_IN_PLAN' && ok "saying why" || no "task 2 result"
[ "$(db "SELECT group_concat(model, ',') FROM (SELECT model FROM runs WHERE task_id = 2 ORDER BY id)")" = "big," ] && ok "after its own model and the default" || no "task 2 models"
"$bin" set fallback-models "also-big, in-plan" > /dev/null
"$bin" get fallback-models | grep -q 'fallback-models = also-big, in-plan' && ok "fallback-models is kept" || no "get"
"$bin" set fallback-models 'x; rm' > /dev/null 2>&1; [ $? = 2 ] && ok "and must be model names" || no "bad fallback-models taken"
"$bin" task "fake:planned" --repo "$repo" --model big > /dev/null    # 3
wait_for 20 '[ "$(state 3)" = done ]' && ok "with them the task gets done" || no "task 3: $(state 3)"
[ "$(db "SELECT group_concat(model, ',') FROM (SELECT model FROM runs WHERE task_id = 3 ORDER BY id)")" = "big,also-big,in-plan" ] && ok "going down the list in order" || no "task 3 models"
grep -q "task 3 taken off w2 (big isn't in w2's plan, going on with also-big)" "$AGENTNET_HOME/service.log" && ok "each change of model is logged" || no "model log"
[ "$(db "SELECT state FROM workers WHERE name = 'w2'")" = ready ] && ok "and the worker isn't paused for it" || no "w2 paused"
exit $fail
