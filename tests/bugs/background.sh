#!/bin/sh
# Runs and checks only kill their process group when they're late or
# stopped, and only end once both pipes close. So:
#   - a background process a run or a check starts (a dev server, a test
#     server) keeps running after it ends, holding its ports
#   - one that keeps the pipes open keeps the task 'running', or the check
#     going, until the 30 min (20 min) limit, which then fails it
name=background
. "$(dirname "$0")/lib.sh"
worker w1 <<'CC'
#!/bin/sh
case "$2" in
  *RUN-QUIET*) sleep 300 > /dev/null 2>&1 & echo $! > "$HOME/bg-run-quiet.pid" ;;
  *RUN-LOUD*) sleep 300 & echo $! > "$HOME/bg-run-loud.pid"; echo $$ > "$HOME/loud-leader.pid" ;;
esac
cat "$HOME/fixtures/simple.ndjson"
CC
h=$(home_of w1); v="$AGENTNET_HOME/verify"
extra_cleanup() { for f in "$h"/bg-*.pid "$v"/bg-*.pid; do [ -f "$f" ] && kill "$(cat "$f")" 2>/dev/null; done; }
alive() { [ -f "$1" ] && kill -0 "$(cat "$1")" 2>/dev/null; }
db "UPDATE workers SET state = 'ready'"
make_repo "$tmp/repo"
"$bin" task "RUN-QUIET: start a dev server" --repo "$tmp/repo" --test 'sleep 300 > /dev/null 2>&1 & echo $! > "$HOME/bg-check-1.pid"' > /dev/null
"$bin" up --no-boss > /dev/null
wait_for 30 '[ -n "$(db "SELECT verify FROM tasks WHERE id = 1")" ]' || no "task 1 was never checked"
sleep 1
alive "$h/bg-run-quiet.pid" && no "a process task 1's run started in the background still runs after the run ended" || ok "a run's background processes end with it"
alive "$v/bg-check-1.pid" && no "a process task 1's check started in the background still runs after the check ended" || ok "a check's background processes end with it"

"$bin" task "simple" --repo "$tmp/repo" --test 'sleep 300 & echo $! > "$HOME/bg-check-2.pid"' > /dev/null
wait_for 30 '[ -s "$v/bg-check-2.pid" ]' || no "task 2's check never started"
wait_for 10 '[ -n "$(db "SELECT verify FROM tasks WHERE id = 2")" ]' && ok "a check ends when its test exits" || no "10 s after task 2's test command exited its check is still going (a background process holds its output)"

"$bin" task "RUN-LOUD: start a dev server" --repo "$tmp/repo" > /dev/null
wait_for 20 '[ -s "$h/loud-leader.pid" ]' || no "task 3 never started"
wait_for 10 '[ "$(ps -o stat= -p "$(cat "$h/loud-leader.pid")" | cut -c1)" = Z ]'
wait_for 10 '[ "$(state 3)" = done ]' && ok "a run ends when its program exits" || no "10 s after task 3's command-code exited the task is $(state 3) (a background process holds its output)"
exit $fail
