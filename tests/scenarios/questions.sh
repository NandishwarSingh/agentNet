#!/bin/sh
# A worker asks instead of guessing (PLAN.md D12): its task waits for an
# answer with its changes kept and no check run, the boss gets one line,
# and the answer continues the same conversation. If that worker is gone,
# the next one is told the question and the answer. macOS only.
cd "$(dirname "$0")/../.." || exit 1
if [ "$(uname -s)" != "Darwin" ]; then echo "SKIP scenario/questions (needs macOS)"; exit 0; fi
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
trap '"$bin" down > /dev/null 2>&1; rm -rf "$tmp"' EXIT
fail=0
ok() { echo "PASS questions: $1"; }
no() { echo "FAIL questions: $1"; [ -f "$AGENTNET_HOME/service.log" ] && sed 's/^/  log: /' "$AGENTNET_HOME/service.log" | tail -4; fail=1; }
db() { sqlite3 "$AGENTNET_HOME/agentnet.db" "$1"; }
state() { db "SELECT state FROM tasks WHERE id = $1"; }
wait_for() { i=0; while [ $i -lt $(( $1 * 10 )) ]; do if eval "$2"; then return 0; fi; sleep 0.1; i=$((i + 1)); done; return 1; }
for w in w1 w2; do
    "$bin" add $w --no-login > /dev/null
    h="$AGENTNET_HOME/boxes/$w"
    mkdir -p "$h/fixtures"; cp tests/fixtures/command-code/*.ndjson "$h/fixtures/"
    cp tests/fixtures/command-code/fake-command-code "$h/.local/bin/command-code"
done
db "UPDATE workers SET state = 'ready'"
at=@; repo="$tmp/repo"; git init -q "$repo"; echo "start" > "$repo/README.md"
git -C "$repo" add -A; git -C "$repo" -c user.name=t -c user.email="t${at}example.invalid" commit -q -m one
result() { printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}' "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"task_result\",\"arguments\":{\"id\":$1}}}" | "$bin" mcp | tail -1; }

"$bin" task "fake:ask" --repo "$repo" --worker w1 --test "true" > /dev/null
"$bin" up --no-boss > /dev/null
wait_for 15 '[ "$(state 1)" = needs-input ]' && ok "a question puts the task in needs-input" || no "state $(state 1)"
sleep 1
[ -z "$(db "SELECT verify FROM tasks WHERE id = 1")" ] && [ "$(state 1)" = needs-input ] && ok "and nothing is checked yet" || no "checked: $(db "SELECT verify FROM tasks WHERE id = 1")"
n=$("$bin" events --since 0 --once | grep -c 'task 1 (w1) needs an answer: Which colour, red or blue?$')
[ "$n" = 1 ] && [ "$("$bin" events --since 0 --once | wc -l | tr -d ' ')" = 2 ] && ok "the boss gets one line, with the question" || no "events: $("$bin" events --since 0 --once)"
"$bin" events --since 0 --once | grep -q ' worker w1 is free: nothing is queued for it$' && ok "and one that the worker is free meanwhile" || no "no free line"
grep -q '^+asked' "$AGENTNET_HOME/tasks/1/changes.diff" && ok "its changes so far are kept" || no "no diff"
"$bin" status | grep -q '^waiting for an answer: task 1$' && ok "status says it's waiting" || no "status"
r=$(result 1)
echo "$r" | grep -q "the worker's question (written by the worker" && echo "$r" | grep -q '| >>>' && ok "task_result shows the question inside the fence, which it can't close" || no "task_result: $r"
"$bin" answer 1 "fake:followup blue" > /dev/null
wait_for 15 '[ "$(state 1)" = done ] && [ -n "$(db "SELECT verify FROM tasks WHERE id = 1")" ]' && ok "after the answer it's done and checked" || no "after the answer: $(state 1)"
grep -q '^ask1$' "$AGENTNET_HOME/boxes/w1/last-args" && grep -q 'fake:followup blue' "$AGENTNET_HOME/boxes/w1/last-prompt" && ok "in the same conversation" || no "resume"
grep -q '^+asked' "$AGENTNET_HOME/tasks/1/changes.diff" && grep -q '^+followup' "$AGENTNET_HOME/tasks/1/changes.diff" && ok "with the changes from before and after" || no "diff"

"$bin" task "fake:ask" --repo "$repo" --worker w1 > /dev/null
wait_for 15 '[ "$(state 2)" = needs-input ]' || no "task 2: $(state 2)"
"$bin" rm w1 > /dev/null
"$bin" answer 2 "fake:followup red" > /dev/null
wait_for 15 '[ "$(state 2)" = done ]' && ok "with the asker gone, another worker finishes it" || no "task 2: $(state 2)"
p="$AGENTNET_HOME/boxes/w2/last-prompt"
grep -q '^Which colour, red or blue?' "$p" && grep -q 'fake:followup red' "$p" && ok "and is told both the question and the answer" || no "prompt: $(cat "$p")"
[ "$(grep -c '^>>>' "$p")" = 1 ] && ok "with the question fenced" || no "fence"
"$bin" task "fake:ask" --repo "$repo" > /dev/null
wait_for 15 '[ "$(state 3)" = needs-input ]'; "$bin" cancel 3 > /dev/null && [ "$(state 3)" = cancelled ] && ok "a waiting task can be cancelled" || no "cancel: $(state 3)"
"$bin" down > /dev/null
exit $fail
