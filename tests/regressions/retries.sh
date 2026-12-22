#!/bin/sh
# Retries were counted together: a task that had lost its connection three
# times was given up on at its first crash, and an answered task went on
# with what was left. Each kind has its own count now, back to 0 after an
# answer.
name=retries
export AGENTNET_RETRY_BASE_MS=200
. "$(dirname "$0")/lib.sh"
worker w1 <<'CC'
#!/bin/sh
n=$(cat "$HOME/n" 2>/dev/null || echo 0); n=$((n + 1)); echo $n > "$HOME/n"
case $n in
    1|2|3) echo "Error: Unable to connect to the API." >&2; exit 1 ;;
    4|5|7|8) kill -9 $$ ;;
esac
echo "run $n" >> README.md; cat "$HOME/fixtures/simple.ndjson"
CC
db "UPDATE workers SET state = 'ready'"
make_repo "$tmp/repo"
"$bin" task "one" --repo "$tmp/repo" > /dev/null
"$bin" up --no-boss > /dev/null
wait_for 30 '[ "$(state 1)" = done ] || [ "$(state 1)" = failed ]'
[ "$(state 1)" = done ] && ok "3 lost connections and then 2 crashes: still done" || no "task: $(state 1) $(db "SELECT result FROM tasks")"
[ "$(db "SELECT connection_tries, crash_tries, attempts FROM tasks")" = "3|2|5" ] && ok "each kind is counted by itself" || no "tries $(db "SELECT connection_tries, crash_tries, attempts FROM tasks")"
wait_for 5 '[ -n "$(db "SELECT verify FROM tasks")" ]'
"$bin" answer 1 "again" > /dev/null
wait_for 20 '[ "$(cat "$(home_of w1)/n")" = 9 ] && [ "$(state 1)" = done ] || [ "$(state 1)" = failed ]'
[ "$(state 1)" = done ] && ok "after an answer it can crash twice again" || no "after the answer: $(state 1) $(db "SELECT result FROM tasks")"
[ "$(db "SELECT connection_tries, crash_tries FROM tasks")" = "0|2" ] && ok "with the counts started over" || no "tries $(db "SELECT connection_tries, crash_tries FROM tasks")"
exit $fail
