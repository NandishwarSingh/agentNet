#!/bin/sh
# On 2026-12-23 a worker ran a program that printed without stopping, and
# its task's events.ndjson grew to 2.5 GB of tool_update lines. The first fix
# left them all out but the last, as if each repeated the output so far. They
# don't: each holds only what was printed since the one before it, so a
# command that was stopped lost its output. Now the log takes 256 KB of one
# command's updates, and the newest 128 KB more if the command never ends.
# message_update lines do repeat, the whole message each time, and stay out.
name=noisy-command
. "$(dirname "$0")/lib.sh"
worker w1 <<'CC'
#!/bin/sh
ev() { printf '{"type":"event","event":%s}\n' "$1"; }
start() { ev '{"type":"tool_queued","toolCallId":"'"$1"'","toolName":"shell_command","input":{"command":"yes"}}'; }
end() { ev '{"type":"tool_completed","toolCallId":"'"$1"'","toolName":"shell_command","result":[{"type":"text","text":"the end of '"$1"'"}]}'; }
updates() { sh "$HOME/updates.sh" "$@"; }
result() { tail -1 "$HOME/fixtures/simple.ndjson"; }
ev '{"type":"turn_start"}'
case "$2" in
    stuck*) start t; updates t 1 40; sleep 30 ;;
    endless*) start t; updates t 1 12500; kill -9 $$ ;;
    noisy*) start t; updates t 1 12500; end t; result ;;
    two*) start t; start u; updates t 1 150; updates u 1 150; end t; updates u 151 200; kill -9 $$ ;;
    message*) ev '{"type":"message_start"}'
        awk 'BEGIN { for (i = 1; i <= 1500; i++) { text = text "word" i " "
            printf "{\"type\":\"event\",\"event\":{\"type\":\"message_update\",\"content\":[{\"type\":\"text\",\"text\":\"%s\"}]}}\n", text }
            printf "{\"type\":\"event\",\"event\":{\"type\":\"message_end\",\"content\":[{\"type\":\"text\",\"text\":\"%s\"}]}}\n", text }'
        result ;;
    unfinished*) start t; updates t 1 5; printf '%s' "$(updates t 6 6)" ;;
    full*) start t; updates t 1 100; printf '%s' "$(updates t 101 101)" ;;
    unended*) start t; updates t 1 100; result ;;
    cut*) printf '{"type":"event","event":{"type":"message_st' ;;
esac
CC
# updates.sh <id> <first> <last>: a command's updates, each with the next
# 4000 characters of its output, which start with the update's number
cat > "$(home_of w1)/updates.sh" <<'UP'
awk -v id="$1" -v first="$2" -v last="$3" 'BEGIN { for (i = 0; i < 3994; i++) pad = pad "x"
    for (i = first; i <= last; i++) printf "{\"type\":\"event\",\"event\":{\"type\":\"tool_update\",\"toolCallId\":\"%s\",\"toolName\":\"shell_command\",\"partial\":[{\"type\":\"text\",\"text\":\"%05d %s\"}]}}\n", id, i, pad }'
UP
run() { "$bin" run w1 "$@" > "$tmp/out" 2>&1; log=$(sed -n 's/^events: //p' "$tmp/out"); }
size() { wc -c < "$log" | tr -d ' '; }
# the log's lines in order: a command's updates as id:first-last, others by type
lines() {
    awk 'function flush() { if (id != "") printf "%s:%d-%d ", id, first, last; id = "" }
        match($0, /"type":"tool_update","toolCallId":"[^"]*"/) {
            i = substr($0, RSTART + 35, RLENGTH - 36); match($0, /"text":"[0-9]+/); n = substr($0, RSTART + 8, 5) + 0
            if (i != id || n != last + 1) { flush(); id = i; first = n }
            last = n; next }
        { flush(); sub(/^{"type":"event","event":/, ""); split($0, part, "\""); printf "%s ", part[4] }
        END { flush() }' "$log" | sed 's/ $//'
}
# has <what> <the lines the log should have> <outcome>
has() {
    if [ "$(lines)" = "$2" ] && grep -q "outcome: $3" "$tmp/out"; then ok "$1"; else no "$1: $(size) bytes: $(lines); $(head -1 "$tmp/out")"; fi
}

run "stuck" --timeout 3
has "a stopped command's updates are all in the log" "turn_start tool_queued t:1-40" timed-out
sh "$(home_of w1)/updates.sh" t 1 40 > "$tmp/sent"; grep '"tool_update"' "$log" | cmp -s - "$tmp/sent" && ok "just as they came" || no "the updates in the log differ from what was sent"

run "endless"
has "of 50 MB that never ended, the start and the end are kept" "turn_start tool_queued t:1-64 t:12469-12500" failed
[ "$(size)" -lt 1000000 ] && ok "in less than 1 MB" || no "the log is $(size) bytes"

run "noisy"
has "of 50 MB from a command that ended, the start is kept" "turn_start tool_queued t:1-64 tool_completed result" "done"
grep -q 'the end of t' "$log" && [ "$(size)" -lt 1000000 ] && ok "and its end, in less than 1 MB" || no "noisy: $(size) bytes"

run "two"
has "one command's end drops only its own updates" "turn_start tool_queued tool_queued t:1-64 u:1-64 tool_completed u:169-200" failed

run "message"
has "a long message is in the log once" "turn_start message_start message_end result" "done"
grep -q 'word1500 ' "$log" && [ "$(size)" -lt 30000 ] && ok "all of it, without its 9 MB of updates" || no "message: $(size) bytes"

run "unfinished"
has "a last update without its newline is kept" "turn_start tool_queued t:1-6" failed
run "full"
has "also when the log has its share" "turn_start tool_queued t:1-64 t:70-101" failed

run "unended"
has "the kept updates come before the result" "turn_start tool_queued t:1-64 t:69-100 result" "done"

run "cut off"
tail -1 "$log" | grep -q 'message_st$' && [ "$(tail -c 1 "$log" | od -An -c | tr -d ' ')" = '\n' ] && ok "a line that was cut off is kept, on its own line" || no "cut off: $(tail -c 80 "$log")"
exit $fail
