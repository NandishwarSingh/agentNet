#!/bin/sh
# Follow-ups in the same conversation (PLAN.md C3): an answer to a done
# task goes back to the worker that did it and resumes its Command Code
# session in the workspace it left; if that worker is gone, another one
# starts from the changes so far. macOS only.
cd "$(dirname "$0")/../.." || exit 1
if [ "$(uname -s)" != "Darwin" ]; then echo "SKIP scenario/followups (needs macOS)"; exit 0; fi
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
trap '"$bin" down > /dev/null 2>&1; rm -rf "$tmp"' EXIT
fail=0
ok() { echo "PASS followups: $1"; }
no() { echo "FAIL followups: $1"; [ -f "$AGENTNET_HOME/service.log" ] && sed 's/^/  log: /' "$AGENTNET_HOME/service.log" | tail -4; fail=1; }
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
"$bin" task "fake:good" --repo "$repo" --worker w1 > /dev/null
"$bin" up --no-boss > /dev/null
wait_for 15 '[ "$(state 1)" = done ]' || no "task 1 first run"
session=$(db "SELECT session FROM tasks WHERE id = 1")
[ -n "$session" ] && ok "the first run's session is kept ($session)" || no "no session"
if "$bin" answer 1 "" > /dev/null 2>&1; then no "an empty answer is refused"; else ok "an empty answer is refused"; fi
out=$("$bin" answer 1 "fake:followup tighten the wording" 2>&1)
echo "$out" | grep -q "back in the queue for w1, continuing its conversation" && ok "an answer to a done task goes back to its worker" || no "answer: $out"
wait_for 15 '[ "$(state 1)" = done ]' && grep -q 'task 1 continued on w1 (same conversation)' "$AGENTNET_HOME/service.log" && ok "w1 continued the same conversation" || no "resume on w1"
grep -q -- '--resume' "$AGENTNET_HOME/boxes/w1/last-args" && grep -q "^$session\$" "$AGENTNET_HOME/boxes/w1/last-args" && ok "with --resume and the first run's session" || no "resume args"
grep -q '^The boss read what you did on this task and replied:' "$AGENTNET_HOME/boxes/w1/last-prompt" && ok "the answer is the new prompt" || no "resume prompt"
d=$(db "SELECT diff_path FROM tasks WHERE id = 1")
grep -q '^+good' "$d" && grep -q '^+followup-saw-previous' "$d" && ok "in the workspace it left, so the diff has both runs' changes" || no "diff after resume"
[ -z "$(db "SELECT answer FROM tasks WHERE id = 1")" ] && ok "the answer is cleared once delivered" || no "answer not cleared"

"$bin" rm w1 > /dev/null
out=$("$bin" answer 1 "fake:followup once more" 2>&1)
echo "$out" | grep -q "back in the queue for any worker, starting from its changes so far" && ok "with its worker gone, any worker takes the answer" || no "fallback answer: $out"
wait_for 15 '[ "$(state 1)" = done ]' && [ "$(db "SELECT worker FROM tasks WHERE id = 1")" = w2 ] && ok "w2 did it" || no "fallback run"
grep -q -- '--resume' "$AGENTNET_HOME/boxes/w2/last-args" && no "w2 shouldn't resume w1's session" || ok "without resuming someone else's session"
grep -q 'The boss looked at the last attempt and answered:' "$AGENTNET_HOME/boxes/w2/last-prompt" && grep -q 'fake:good' "$AGENTNET_HOME/boxes/w2/last-prompt" && ok "its prompt has the instructions and the answer" || no "fallback prompt"
grep -q 'followup-saw-previous' "$AGENTNET_HOME/boxes/w2/agentnet/tasks/1/repo/README.md" && ok "and starts from the earlier changes" || no "fallback start"
"$bin" task "fake:hang" --repo "$repo" > /dev/null
wait_for 10 '[ "$(state 2)" = running ]'
"$bin" answer 2 "use tabs" 2>&1 | grep -q "gets it at its next step" && grep -q "use tabs" "$AGENTNET_HOME"/tasks/2/mail/in/note-*.txt && ok "a running task is told what the boss says" || no "an answer to a running task"
db "INSERT INTO tasks (repo, base, instructions, state, created_at, want_worker) SELECT repo, base, instructions, 'queued', created_at, 'gone' FROM tasks WHERE id = 1"
if "$bin" answer "$(db "SELECT max(id) FROM tasks")" "x" > /dev/null 2>&1; then no "a queued task can't be answered"; else ok "a queued task can't be answered"; fi
db "DELETE FROM tasks WHERE want_worker = 'gone'"
"$bin" down > /dev/null
exit $fail
