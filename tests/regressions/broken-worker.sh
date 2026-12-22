#!/bin/sh
# A worker that can't start on a task (its clone or command-code fails)
# used to fail the task and take the next one, emptying the queue. Now it's
# paused and the tasks go to another worker. A task whose repo is gone
# still fails, and pauses nobody.
name=broken-worker
. "$(dirname "$0")/lib.sh"
worker a1 < tests/fixtures/command-code/fake-command-code
mkdir -p "$(home_of a1)/agentnet/tasks"; chmod 500 "$(home_of a1)/agentnet/tasks"
worker a2 <<'CC'
#!/no/such/interpreter
CC
db "UPDATE workers SET state = 'ready'"
make_repo "$tmp/repo"; make_repo "$tmp/gone"
for i in 1 2 3; do "$bin" task "fake:good $i" --repo "$tmp/repo" > /dev/null; done
"$bin" up --no-boss > /dev/null
wait_for 15 '[ "$(db "SELECT count(*) FROM workers WHERE state = \"paused\"")" = 2 ]' && ok "workers that can't start a task are paused" || no "workers: $(db "SELECT name, state FROM workers")"
[ "$(db "SELECT count(*) FROM tasks WHERE state = 'queued'")" = 3 ] && ok "and no task failed" || no "tasks: $(db "SELECT id, state, result FROM tasks")"
[ "$(db "SELECT count(*) FROM events WHERE kind = 'worker-down' AND detail LIKE '%couldn''t start task%'")" = 2 ] && ok "the boss hears why, once per worker" || no "events: $(db "SELECT detail FROM events WHERE kind = 'worker-down'")"
worker b1 < tests/fixtures/command-code/fake-command-code
db "UPDATE workers SET state = 'ready' WHERE name = 'b1'"
wait_for 20 '[ "$(db "SELECT count(*) FROM tasks WHERE state = \"done\" AND worker = \"b1\"")" = 3 ]' && ok "another worker does all three" || no "tasks: $(db "SELECT id, state, worker, result FROM tasks")"
"$bin" down > /dev/null
"$bin" task "fake:good" --repo "$tmp/gone" --worker b1 > /dev/null; mv "$tmp/gone" "$tmp/moved"
"$bin" up --no-boss > /dev/null
wait_for 10 '[ "$(state 4)" = failed ]' && db "SELECT result FROM tasks WHERE id = 4" | grep -q '^its repo is gone: ' && ok "a task whose repo is gone fails, saying so" || no "task 4: $(state 4) $(db "SELECT result FROM tasks WHERE id = 4")"
[ "$(db "SELECT state FROM workers WHERE name = 'b1'")" = ready ] && ok "and its worker isn't paused" || no "b1 paused"
exit $fail
