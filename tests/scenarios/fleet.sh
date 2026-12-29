#!/bin/sh
# Adding and removing workers while agentNet runs (PLAN.md C1): removing a
# busy worker puts its task back with its partial work and its last words,
# a newly added worker takes it within a minute and finishes it, down keeps
# partial work too, and a task's own model reaches the worker. macOS only.
cd "$(dirname "$0")/../.." || exit 1
if [ "$(uname -s)" != "Darwin" ]; then echo "SKIP scenario/fleet (needs macOS)"; exit 0; fi
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
trap '"$bin" down > /dev/null 2>&1; rm -rf "$tmp"' EXIT
fail=0
ok() { echo "PASS fleet: $1"; }
no() { echo "FAIL fleet: $1"; [ -f "$AGENTNET_HOME/service.log" ] && sed 's/^/  log: /' "$AGENTNET_HOME/service.log" | tail -4; fail=1; }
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
"$bin" task "fake:halfway" --repo "$repo" > /dev/null
"$bin" up --no-boss > /dev/null
wait_for 15 '[ "$(state 1)" = running ] && grep -q partial-work "$AGENTNET_HOME/boxes/w1/agentnet/tasks/1/repo/README.md" 2>/dev/null' && ok "w1 is halfway through task 1" || no "task 1 halfway on w1"
sleep 0.5
out=$("$bin" rm w1 2>&1) && echo "$out" | grep -q "task 1 went back to the queue with its partial work" && ok "rm of a busy worker says where its task went" || no "rm: $out"
[ "$(state 1)" = queued ] && ok "task 1 is back in the queue" || no "state $(state 1)"
"$bin" ls | grep -q '^w1 ' && no "w1 still listed" || ok "w1 is gone"
if ps -axo command= | grep -F "$AGENTNET_HOME/boxes/w1" | grep -v grep > /dev/null; then no "w1's processes left running"; else ok "nothing of w1's run left running"; fi
grep -q '^+partial-work' "$AGENTNET_HOME/tasks/1/partial.diff" && ok "its partial change is kept" || no "partial.diff"
grep -q 'Halfway: README changed, tests next.' "$AGENTNET_HOME/tasks/1/handoff.txt" && ok "and what it last said" || no "handoff note"
[ "$(db "SELECT kind || ' ' || worker FROM runs WHERE task_id = 1 ORDER BY id LIMIT 1")" = "removed w1" ] && ok "the run that was cut short is recorded as removed" || no "removed run"

start=$(date +%s)
mkworker w2
wait_for 60 '[ "$(state 1)" = done ]' && ok "a worker added later takes the task and finishes it" || no "w2 finishing task 1"
took=$(( $(date +%s) - start ))
[ $took -le 60 ] && ok "within a minute of being added (${took}s)" || no "took ${took}s"
grep -q 'An earlier attempt at this task (on worker w1) was stopped: worker w1 was removed' "$AGENTNET_HOME/boxes/w2/last-prompt" && grep -q 'Halfway: README changed' "$AGENTNET_HOME/boxes/w2/last-prompt" && ok "w2 was told what w1 did and said" || no "handoff in w2's prompt"
d=$(db "SELECT diff_path FROM tasks WHERE id = 1")
grep -q '^+partial-work' "$d" && grep -q '^+finished' "$d" && ok "the final diff has w1's and w2's work" || no "final diff"

# down while a task is halfway keeps its partial work too
"$bin" task "fake:halfway" --repo "$repo" --model task-model-7 > /dev/null
wait_for 15 '[ "$(state 2)" = running ] && grep -q partial-work "$AGENTNET_HOME/boxes/w2/agentnet/tasks/2/repo/README.md" 2>/dev/null' || no "task 2 halfway"
grep -q '^task-model-7$' "$AGENTNET_HOME/boxes/w2/last-args" && ok "a task's own model reaches the worker" || no "task model"
sleep 0.5
"$bin" down > /dev/null
[ "$(state 2)" = queued ] && grep -q '^+partial-work' "$AGENTNET_HOME/tasks/2/partial.diff" && ok "down keeps a halfway task's partial work" || no "down partial"
exit $fail
