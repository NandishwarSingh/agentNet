#!/bin/sh
# On 2026-12-23 a worker ran a program that printed without stopping, and
# its task's events.ndjson grew to 2.5 GB: Command Code sends a running
# command's latest output, up to 96 KB, again with every update. The log
# leaves those updates out. The output is in the event for the command's end,
# and for a command that never got there the last update is kept.
name=noisy-command
. "$(dirname "$0")/lib.sh"
worker w1 <<'CC'
#!/bin/sh
ev() { printf '{"type":"event","event":%s}\n' "$1"; }
updates() { awk -v n="$1" 'BEGIN { for (i = 0; i < 4000; i++) pad = pad "x"
    for (i = 1; i <= n; i++) printf "{\"type\":\"event\",\"event\":{\"type\":\"tool_update\",\"toolCallId\":\"t\",\"toolName\":\"shell_command\",\"partial\":[{\"type\":\"text\",\"text\":\"%s update %d.\"}]}}\n", pad, i }'; }
ev '{"type":"turn_start"}'
ev '{"type":"tool_queued","toolCallId":"t","toolName":"shell_command","input":{"command":"yes"}}'
case "$2" in
    *"noisy"*) updates 3000
        ev '{"type":"tool_completed","toolCallId":"t","toolName":"shell_command","result":[{"type":"text","text":"all of the output"}]}'
        cat "$HOME/fixtures/simple.ndjson" ;;
    *"stuck"*) updates 500; sleep 30 ;;
    *"second one"*) updates 5; ev '{"type":"tool_completed","toolCallId":"t","toolName":"shell_command","result":[]}'
        ev '{"type":"tool_queued","toolCallId":"u","toolName":"shell_command","input":{"command":"sleep"}}'; sleep 30 ;;
    *"cut off"*) printf '{"type":"event","event":{"type":"message_st' ;;
esac
CC
run() { "$bin" run w1 "$@" > "$tmp/out" 2>&1; log=$(sed -n 's/^events: //p' "$tmp/out"); }
size() { wc -c < "$log" | tr -d ' '; }
updates_in() { grep -c '"type":"tool_update"' "$log"; }

run "noisy"
grep -q 'outcome: done' "$tmp/out" && grep -q 'tool calls: 1' "$tmp/out" && ok "a noisy command's run finishes" || no "run: $(cat "$tmp/out")"
[ "$(size)" -lt 20000 ] && [ "$(updates_in)" = 0 ] && ok "12 MB of updates stay out of the log" || no "the log is $(size) bytes, with $(updates_in) updates"
grep -q 'all of the output' "$log" && grep -q '"type":"result"' "$log" && ok "the output and the result are in it" || no "log: $(cut -c1-200 "$log")"

run "stuck" --timeout 3
grep -q 'outcome: timed-out' "$tmp/out" && [ "$(updates_in)" = 1 ] && grep -q ' update 500\.' "$log" && ok "a command that never ended keeps its last update" || no "stuck: $(updates_in) updates, $(size) bytes"

run "second one" --timeout 2
[ "$(updates_in)" = 0 ] && ok "but not the last update of one that had ended" || no "second one: $(updates_in) updates"

run "cut off"
tail -1 "$log" | grep -q 'message_st$' && [ "$(tail -c 1 "$log" | od -An -c | tr -d ' ')" = '\n' ] && ok "a line that was cut off is kept, on its own line" || no "cut off: $(tail -c 80 "$log")"
exit $fail
