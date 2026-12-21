#!/bin/sh
# agentNet rm on a busy worker marks it 'removing' and waits for the
# service to take its run off. The service only looks at workers it has a
# run for, so if the run ends by itself first (here: while the service is
# busy cloning for another worker), the worker stays 'removing' for good,
# rm fails after 60 s, and a task pinned to that worker is never run or
# unpinned.
name=rm-race
. "$(dirname "$0")/lib.sh"
for w in w1 w2; do
    worker $w <<'CC'
#!/bin/sh
echo $$ > "$HOME/run.pid"; cat "$HOME/fixtures/simple.ndjson"; sleep 3
CC
done
h1=$(home_of w1); h2=$(home_of w2); h2r=$(cd "$h2" && pwd -P)
# w2's clone takes a while (a hook that sleeps stands in for a big repo)
mkdir -p "$h2/hooks"; printf '[core]\n\thooksPath = %s/hooks\n' "$h2r" > "$h2/.gitconfig"
printf '#!/bin/sh\ntouch "$HOME/cloning"; sleep 8\n' > "$h2/hooks/post-checkout"; chmod +x "$h2/hooks/post-checkout"
db "UPDATE workers SET state = 'ready' WHERE name = 'w1'"
make_repo "$tmp/repo"
"$bin" task "one" --repo "$tmp/repo" --worker w1 > /dev/null
"$bin" task "two" --repo "$tmp/repo" --worker w2 > /dev/null
"$bin" task "three, also for w1" --repo "$tmp/repo" --worker w1 > /dev/null
"$bin" up --no-boss > /dev/null
wait_for 20 '[ -s "$h1/run.pid" ]'
db "UPDATE workers SET state = 'ready' WHERE name = 'w2'"
wait_for 20 '[ -e "$h2/cloning" ]'
wait_for 10 '[ "$(ps -o stat= -p "$(cat "$h1/run.pid")" | cut -c1)" = Z ]'
"$bin" rm w1 > "$tmp/rm.out" 2>&1 && ok "rm finished" || no "rm failed: $(cat "$tmp/rm.out")"
w=$(db "SELECT state FROM workers WHERE name = 'w1'")
[ -z "$w" ] && ok "w1 is gone" || no "w1 is left '$w'"
[ "$(db "SELECT want_worker FROM tasks WHERE id = 3")" = "" ] && ok "task 3 can go to any worker" || no "task 3 is still pinned to w1 ($(state 3))"
exit $fail
