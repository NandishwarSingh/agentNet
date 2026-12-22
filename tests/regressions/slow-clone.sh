#!/bin/sh
# Making a workspace and collecting a diff used to stop the whole service
# until git was done. A fifo among the source repo's objects holds a clone
# up here, and a clean filter holds up a diff.
name=slow-clone
. "$(dirname "$0")/lib.sh"
worker w1 < tests/fixtures/command-code/fake-command-code
worker w2 < tests/fixtures/command-code/fake-command-code
worker w3 <<'CC'
#!/bin/sh
git config filter.slow.clean 'sleep 6; cat'; echo 'slow.txt filter=slow' > .git/info/attributes
echo slow > slow.txt; touch "$HOME/ran"; cat "$HOME/fixtures/simple.ndjson"
CC
db "UPDATE workers SET state = 'ready'"
make_repo "$tmp/repo"; make_repo "$tmp/slow"
mkdir -p "$tmp/slow/.git/objects/pack"; mkfifo "$tmp/slow/.git/objects/pack/held"
"$bin" task "fake:good" --repo "$tmp/slow" --worker w1 > /dev/null
"$bin" task "slow diff" --repo "$tmp/repo" --worker w3 > /dev/null
"$bin" up --no-boss > /dev/null
wait_for 10 '[ "$(state 1)" = running ] && [ -f "$(home_of w3)/ran" ]' || no "setup: $(db "SELECT id, state FROM tasks")"
t0=$(date +%s)
"$bin" task "fake:slow" --repo "$tmp/repo" --worker w2 > /dev/null
wait_for 8 '[ "$(state 3)" = done ]'
[ "$(state 3)" = done ] && [ "$(state 1)" = running ] && ok "another worker's task runs and finishes during a clone ($(( $(date +%s) - t0 )) s)" || no "states: $(db "SELECT id, state FROM tasks")"
[ "$(state 2)" = running ] && ok "and while a diff is being collected" || no "task 2 $(state 2)"
wait_for 12 '[ "$(state 2)" = done ]' && grep -q slow.txt "$AGENTNET_HOME/tasks/2/changes.diff" && ok "the slow diff is saved when it's ready" || no "task 2: $(state 2)"
t0=$(date +%s); "$bin" down > "$tmp/down" 2>&1; took=$(( $(date +%s) - t0 ))
[ $took -le 5 ] && [ "$(state 1)" = queued ] && ok "down doesn't wait for the clone, and its task is back in the queue ($took s)" || no "down took $took s, task 1 $(state 1)"
"$bin" up --no-boss > /dev/null
wait_for 10 '[ "$(state 1)" = running ]'
"$bin" cancel 1 > /dev/null; sleep 1.5
pgrep -f "$tmp/slow" > /dev/null && no "a cancelled clone is still running" || ok "cancelling stops the clone"
"$bin" task "fake:good" --repo "$tmp/slow" --worker w1 > /dev/null
wait_for 10 '[ "$(state 4)" = running ]'; sleep 1
: > "$tmp/slow/.git/objects/pack/held" &
pids="$!"
wait_for 10 '[ "$(state 4)" = done ]' && ok "a held-up clone goes on when it can" || no "task 4: $(state 4)"
exit $fail
