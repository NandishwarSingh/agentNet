#!/bin/sh
# agentNet rm on a busy worker marks it 'removing' and waits for the
# service to take its run off. If the run ended by itself first (here:
# while the service is held with SIGSTOP; a slow clone does the same), the
# worker stayed 'removing' for good, rm failed after 60 s, and a task
# pinned to that worker was never run or unpinned.
name=rm-race
. "$(dirname "$0")/lib.sh"
worker w1 <<'CC'
#!/bin/sh
echo $$ > "$HOME/run.pid"; cat "$HOME/fixtures/simple.ndjson"; sleep 3
CC
h1=$(home_of w1)
db "UPDATE workers SET state = 'ready'"
make_repo "$tmp/repo"
"$bin" task "one" --repo "$tmp/repo" --worker w1 > /dev/null
"$bin" task "two, also for w1" --repo "$tmp/repo" --worker w1 > /dev/null
"$bin" up --no-boss > /dev/null
wait_for 20 '[ -s "$h1/run.pid" ]' || no "task 1 never started"
sleep 1
spid=$(db "SELECT pid FROM service")
kill -STOP "$spid"
wait_for 10 '[ "$(ps -o stat= -p "$(cat "$h1/run.pid")" | cut -c1)" = Z ]' || no "the run didn't end while the service was held"
"$bin" rm w1 > "$tmp/rm.out" 2>&1 &
rmpid=$!
wait_for 5 '[ "$(db "SELECT state FROM workers")" = removing ]' || no "rm didn't mark w1"
kill -CONT "$spid"
wait $rmpid && ok "rm finished" || no "rm failed: $(cat "$tmp/rm.out")"
w=$(db "SELECT state FROM workers WHERE name = 'w1'")
[ -z "$w" ] && ok "w1 is gone" || no "w1 is left '$w'"
[ "$(db "SELECT want_worker FROM tasks WHERE id = 2")" = "" ] && ok "task 2 can go to any worker" || no "task 2 is still pinned to w1 ($(state 2))"
exit $fail
