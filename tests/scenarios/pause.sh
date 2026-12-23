#!/bin/sh
# agentNet pause and resume: a paused worker finishes the task it has and
# gets no new one, its pause outlives a limit that ends and a restart of the
# service, and only resume ends it. macOS only.
name=pause
. "$(dirname "$0")/../regressions/lib.sh"
ok() { echo "PASS pause: $1"; }
no() { echo "FAIL pause: $1"; [ -f "$AGENTNET_HOME/service.log" ] && sed 's/^/  log: /' "$AGENTNET_HOME/service.log" | tail -5; fail=1; }
t() { "$bin" task "$2" --repo "$tmp/repo" ${1:+--worker "$1"} > /dev/null; }
go() { touch "$(home_of "$1")/go"; }
is() { wait_for 15 "[ \"\$(state $1)\" = $2 ]"; }
on() { db "SELECT worker FROM tasks WHERE id = $1"; }
# waits <task> <what>: it's still queued after about four passes of the service's loop
waits() { sleep 2; [ "$(state "$1")" = queued ] && ok "$2" || no "$2: task $1 is $(state "$1")"; }
frees() { db "SELECT count(*) FROM events WHERE kind = 'worker-free' AND worker = '$1'"; }
fake() {
    worker "$1" <<'CC'
#!/bin/sh
if [ "$1" = status ]; then echo "Not authenticated" >&2; exit 1; fi
case "$2" in
    *"holds on"*) while [ ! -e "$HOME/go" ]; do sleep 0.1; done; rm "$HOME/go" ;;
esac
cat "$HOME/fixtures/simple.ndjson"
CC
}
fake w1
db "UPDATE workers SET state = 'ready'"
make_repo "$tmp/repo"
"$bin" up --no-boss > /dev/null

t w1 "holds on"; t w1 "ends at once"; is 1 running || no "task 1 didn't start"      # 1, 2
"$bin" pause w1 | grep -q "^w1 is paused: it finishes task 1 and then takes no more$" && ok "pausing a busy worker says it finishes its task" || no "pause w1"
[ "$(state 1)" = running ] && ok "and leaves that task running" || no "task 1 is $(state 1)"
"$bin" status | grep -q "^ *w1 .*paused by you" && ok "status shows the pause" || no "status: $("$bin" status)"
"$bin" ls | grep -q "^w1 .*paused by you" && ok "and so does ls" || no "ls: $("$bin" ls)"
go w1; is 1 done && ok "the task it had gets done" || no "task 1 is $(state 1)"
waits 2 "the next one stays in the queue"
[ "$(frees w1)" = 0 ] && ok "and the boss isn't told it's free" || no "$(frees w1) free events"

"$bin" down > /dev/null; "$bin" up --no-boss > /dev/null
waits 2 "a restart of the service doesn't end the pause"
db "UPDATE workers SET state = 'paused', paused_until = 1 WHERE name = 'w1'"
wait_for 5 '[ "$(db "SELECT state FROM workers")" = ready ]' || no "the limit didn't end"
waits 2 "nor does a limit that ends"

fake w2; db "UPDATE workers SET state = 'ready' WHERE name = 'w2'"
t "" "ends at once"; is 3 done && [ "$(on 3)" = w2 ] && ok "other workers go on" || no "task 3 is $(state 3) on $(on 3)"     # 3

"$bin" resume w1 | grep -q "^w1 takes tasks again$" && ok "resume says so" || no "resume w1"
is 2 done && [ "$(on 2)" = w1 ] && ok "and the task that waited gets done" || no "task 2 is $(state 2) on $(on 2)"
wait_for 5 '[ "$(frees w1)" = 1 ]' && ok "then the boss hears the worker is free" || no "$(frees w1) free events"

db "UPDATE workers SET state = 'needs-login' WHERE name = 'w1'"
"$bin" pause w1 | grep -q "^w1 is paused: it takes no tasks until agentNet resume w1$" && ok "an idle worker can be paused" || no "pause w1 when idle"
"$bin" ls | grep -q "^w1 .*needs-login, paused by you" && ok "both reasons show" || no "ls: $("$bin" ls)"
"$bin" resume w1 | grep -q "^w1 isn't paused by you any more, but it's needs-login$" && ok "resume names what else keeps it back" || no "resume w1 without a login"

"$bin" pause nobody > /dev/null 2>&1; [ $? = 1 ] && ok "a worker that isn't there is an error" || no "pause nobody"
"$bin" pause > /dev/null 2>&1; [ $? = 2 ] && ok "and no name is bad usage" || no "pause without a name"
exit $fail
