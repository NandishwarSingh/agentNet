#!/bin/sh
# The boss is told when a worker runs out of work: once, when its last task
# or its pause is over and nothing is queued for it, and not for a worker
# that was free all along or is held back by max-workers. macOS only.
# tests/unit/free.simp has the same rules without starting any worker.
name=free
. "$(dirname "$0")/../regressions/lib.sh"
ok() { echo "PASS free: $1"; }
no() { echo "FAIL free: $1"; [ -f "$AGENTNET_HOME/service.log" ] && sed 's/^/  log: /' "$AGENTNET_HOME/service.log" | tail -5; fail=1; }
frees() { db "SELECT count(*) FROM events WHERE kind = 'worker-free' AND worker = '$1'"; }
# told <worker> <n> <what>: its nth free event comes
told() { wait_for 15 "[ \"\$(frees $1)\" = $2 ]" && ok "$3" || no "$3: $(frees "$1") free events for $1, not $2"; }
# quiet <worker> <n> <what>: it has n free events and gets no more in 2 s, about four passes of the service's loop
quiet() { sleep 2; [ "$(frees "$1")" = "$2" ] && ok "$3" || no "$3: $(frees "$1") free events for $1, not $2"; }
# a task that holds on until go <worker>, or one that ends at once
t() { "$bin" task "$2" --repo "$tmp/repo" --worker "$1" > /dev/null; }
go() { touch "$(home_of "$1")/go"; }
is() { wait_for 15 "[ \"\$(state $1)\" = $2 ]" || no "task $1 is $(state "$1"), not $2"; }
fake() {
    worker "$1" <<'CC'
#!/bin/sh
if [ "$1" = status ]; then echo "Not authenticated" >&2; exit 1; fi
case "$2" in
    *"holds on"*) while [ ! -e "$HOME/go" ]; do sleep 0.1; done; rm "$HOME/go" ;;
    *"goes wrong"*) echo "Error: it went wrong" >&2; exit 2 ;;
esac
cat "$HOME/fixtures/simple.ndjson"
CC
}
fake w1; fake w2
db "UPDATE workers SET state = 'ready'"
make_repo "$tmp/repo"
"$bin" events --since 0 > "$tmp/events" 2>&1 &
pids=$!
"$bin" up --no-boss > /dev/null
quiet w1 0 "a worker that's free when the service starts isn't news"

t w1 "ends at once"; is 1 done                              # 1
told w1 1 "a worker whose task is over is free"
wait_for 5 'grep -q "Z worker w1 is free: nothing is queued for it$" "$tmp/events"' && ok "and the boss gets the line" || no "events: $(cat "$tmp/events")"
quiet w1 1 "the boss is told once"
t w1 "ends at once"; is 2 done                              # 2
told w1 2 "and again after its next task"

t w1 "holds on"; t w1 "holds on"; is 3 running              # 3, 4
go w1; is 3 done; is 4 running
quiet w1 2 "not while another task is queued for it"
go w1; is 4 done
told w1 3 "but after the last one"

t w1 "holds on"; t w1 "ends at once"; is 5 running          # 5, 6
db "UPDATE tasks SET not_before = (strftime('%s', 'now') + 3600) * 1000 WHERE id = 6"
go w1; is 5 done
quiet w1 3 "nor while a retry it could take is waiting"
"$bin" cancel 6 > /dev/null
told w1 4 "until that's cancelled"

t w1 "goes wrong"; is 7 failed                              # 7
told w1 5 "a worker whose task failed is free"
"$bin" answer 1 "again" > /dev/null
told w1 6 "and one that went on after an answer"; is 1 done
t w1 "holds on"; is 8 running                               # 8
"$bin" cancel 8 > /dev/null
told w1 7 "and one whose task was cancelled"
[ "$(frees w2)" = 0 ] && ok "nothing about the worker that had no task" || no "w2: $(frees w2) free events"

db "UPDATE workers SET state = 'paused', paused_until = (strftime('%s', 'now') + 5) * 1000 WHERE name = 'w2'"
quiet w2 0 "a paused worker isn't free"
told w2 1 "once its pause is over it is"

t w1 "holds on"; t w2 "holds on"; is 9 running; is 10 running   # 9, 10
"$bin" set max-workers 1 > /dev/null
go w1; is 9 done
quiet w1 7 "a worker held back by max-workers isn't free"
go w2; is 10 done
told w1 8 "until the limit lets it go on"
told w2 2 "like the one that kept it back"
"$bin" set max-workers 4 > /dev/null

fake w3; sleep 1; db "UPDATE workers SET state = 'ready' WHERE name = 'w3'"
quiet w3 0 "the first login of a worker that was just added isn't news"
t w3 "holds on"; is 11 running                              # 11
"$bin" rm w3 > /dev/null
[ "$(frees w3)" = 0 ] && ok "a worker being removed isn't free" || no "w3: $(frees w3) free events"
exit $fail
