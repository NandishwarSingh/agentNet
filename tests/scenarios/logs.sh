#!/bin/sh
# A task's output in readable form (PLAN.md D11): messages, tool calls and
# how each run ended, from its events.ndjson. No sandbox needed, so this runs
# on Linux too.
cd "$(dirname "$0")/../.." || exit 1
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
fail=0
ok() { echo "PASS logs: $1"; }
no() { echo "FAIL logs: $1"; sed 's/^/  /' "$tmp/out" | head -8; fail=1; }
run() { "$bin" "$@" > "$tmp/out" 2>&1; }

git init -q "$tmp/repo"
at=@
email="t${at}example.invalid"
git -C "$tmp/repo" -c user.name=t -c user.email="$email" commit -q --allow-empty -m one
run task "say hi" --repo "$tmp/repo" && grep -q "queued task 1" "$tmp/out" || no "queues a task"

run logs 1 && grep -qx "task 1 has no output yet" "$tmp/out" && ok "no output yet" || no "no output yet"

mkdir -p "$AGENTNET_HOME/tasks/1"
cp tests/fixtures/command-code/tools.ndjson "$AGENTNET_HOME/tasks/1/events.ndjson"
run logs 1
grep -q '^== run, session c4cc4d75-7ef2-430d-ba44-5a1830ab161f$' "$tmp/out" && ok "run start" || no "run start"
grep -qx "I'll create the file and run cat." "$tmp/out" && ok "messages" || no "messages"
grep -qx '> shell_command: cat hello.txt' "$tmp/out" && ok "tool line" || no "tool line"
grep -q '^  hi$' "$tmp/out" && ok "tool result" || no "tool result"
grep -qx '== ended: success, 31289 tokens in, 195 out' "$tmp/out" && ok "ended line" || no "ended line"

printf '%s' '{"type":"event","event":{"type":"run_start","sessionId":"half' >> "$AGENTNET_HOME/tasks/1/events.ndjson"
run logs 1
grep -q '== ended: success' "$tmp/out" && ! grep -q 'half' "$tmp/out" && ok "half-written last line skipped" || no "half-written last line skipped"

# a command that was stopped, one that ended while it ran, then a new run
log="$AGENTNET_HOME/tasks/1/events.ndjson"
ev() { printf '{"type":"event","event":{%s}}\n' "$1" >> "$log"; }
start() { ev "\"type\":\"tool_queued\",\"toolCallId\":\"$1\",\"toolName\":\"shell_command\",\"input\":{\"command\":\"$2\"}"; }
update() { ev "\"type\":\"tool_update\",\"toolCallId\":\"$1\",\"toolName\":\"shell_command\",\"partial\":[{\"type\":\"text\",\"text\":\"$2\"}]"; }
: > "$log"
start A "make test"; start B "make lint"
for i in 1 2 3 4 5; do update A "test $i ok\\n"; done
update B "lint so far\\n"; update A "test 6 FAIL"
ev '"type":"tool_completed","toolCallId":"B","toolName":"shell_command","result":[{"type":"text","text":"lint done"}]'
update A "ED\\ntest 7 running"
run logs 1
printf '%s\n' '> shell_command: make test' '> shell_command: make lint' '  lint done' "  (shell_command hasn't finished; its last output:)" '  test 3 ok' '  test 4 ok' '  test 5 ok' '  test 6 FAILED' '  test 7 running' > "$tmp/want"
cmp -s "$tmp/want" "$tmp/out" && ok "an unfinished command shows its last output, one that ended only its result" || no "unfinished command"
echo '{"type":"result","subtype":"error","usage":{"inputTokens":1,"outputTokens":2}}' >> "$log"
ev '"type":"run_start","sessionId":"next"'
run logs 1
[ "$(tail -n 3 "$tmp/out" | tr '\n' '|')" = "  test 7 running|== ended: error, 1 tokens in, 2 out|== run, session next|" ] && ok "before the end of its own run" || no "order"

if run logs 99; then no "unknown task fails"; else grep -q 'agentNet logs: no task 99' "$tmp/out" && ok "unknown task fails" || no "unknown task message"; fi
if run logs; then no "missing argument fails"; else grep -q 'logs <task>' "$tmp/out" && ok "missing argument fails" || no "missing argument message"; fi
exit $fail
