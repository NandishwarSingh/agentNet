#!/bin/sh
# On 2026-12-22 a worker spent 15 of its 30 minutes on one thought, a single
# turn, and wrote nothing; another wrote for 25 minutes and was failed at the
# limit. A run that only thinks is reported and started again once in its
# workspace, a long tool isn't taken for a stall, and a run that's out of
# time is continued once from its changes.
name=stalls
export AGENTNET_STALL_MS=1500 AGENTNET_RUN_MS=9000
. "$(dirname "$0")/lib.sh"
worker w1 <<'CC'
#!/bin/sh
printf '%s' "$2" > "$HOME/last-prompt"
ev() { printf '{"type":"event","event":%s}\n' "$1"; }
think() { i=0; while [ $i -lt $(( $1 * 5 )) ]; do ev '{"type":"thinking_delta","delta":"hm"}'; sleep 0.2; i=$((i + 1)); done; }
turn() { ev '{"type":"turn_end","turnNumber":1,"hadToolCalls":true,"usage":{"inputTokens":100,"outputTokens":7,"cacheReadTokens":50}}'; }
case "$2" in
    *"only thinks once"*) ev '{"type":"turn_start"}'
        case "$2" in *"write a rough version to a file now"*) echo nudged >> README.md; cat "$HOME/fixtures/simple.ndjson"; exit 0 ;; esac
        echo early >> README.md; turn; think 30 ;;
    *"always thinks"*) ev '{"type":"turn_start"}'; think 30 ;;
    *"long tool"*) ev '{"type":"tool_queued","toolCallId":"t","toolName":"shell_command","input":{}}'; sleep 4
        ev '{"type":"tool_completed","toolCallId":"t","toolName":"shell_command","result":[]}'; echo tool >> README.md; cat "$HOME/fixtures/simple.ndjson" ;;
    *"slow work"*) if grep -q half README.md; then echo whole >> README.md; cat "$HOME/fixtures/simple.ndjson"; exit 0; fi
        echo half >> README.md; turn
        while true; do ev '{"type":"tool_queued","toolCallId":"t","toolName":"edit_file","input":{}}'; ev '{"type":"tool_completed","toolCallId":"t","toolName":"edit_file","result":[]}'; sleep 0.3; done ;;
esac
CC
db "UPDATE workers SET state = 'ready'"
make_repo "$tmp/repo"
"$bin" events --since 0 > "$tmp/events" 2>&1 &
pids=$!
"$bin" up --no-boss > /dev/null
t() { "$bin" task "$1" --repo "$tmp/repo" > /dev/null; }
kinds() { db "SELECT group_concat(kind, ',') FROM (SELECT kind FROM runs WHERE task_id = $1 ORDER BY id)"; }
diff_of() { cat "$AGENTNET_HOME/tasks/$1/changes.diff"; }

t "only thinks once"                                        # 1
wait_for 15 '[ "$(state 1)" = done ]' && ok "a run that only thinks is started again and finishes" || no "task 1: $(state 1)"
[ "$(kinds 1)" = "stalled,ok" ] && ok "after one stalled run" || no "runs: $(kinds 1)"
diff_of 1 | grep -q '^+early' && diff_of 1 | grep -q '^+nudged' && ok "keeping what it had written" || no "diff 1"
grep -c 'task 1 (w1) is stalled: ' "$tmp/events" | grep -qx 1 && ok "the boss is told once" || no "events: $(cat "$tmp/events")"
[ "$(db "SELECT tokens_in || ' ' || tokens_out || ' ' || cache_read FROM runs WHERE task_id = 1 AND kind = 'stalled'")" = "100 7 50" ] && ok "a stopped run's tokens are counted" || no "tokens"

t "long tool"                                               # 2
wait_for 12 '[ "$(state 2)" = done ]' && [ "$(kinds 2)" = ok ] && ok "a tool that runs for long isn't a stall" || no "task 2: $(state 2) $(kinds 2)"

t "slow work"                                               # 3
wait_for 25 '[ "$(state 3)" = done ]' && [ "$(kinds 3)" = "timeout,ok" ] && ok "a run that's out of time is continued" || no "task 3: $(state 3) $(kinds 3)"
diff_of 3 | grep -q '^+half' && diff_of 3 | grep -q '^+whole' && ok "from its changes" || no "diff 3"
grep -q 'ran out of time' "$(home_of w1)/last-prompt" && ok "and the next run is told" || no "prompt"

t "always thinks"                                           # 4
wait_for 40 '[ "$(state 4)" = failed ]' && [ "$(kinds 4)" = "stalled,timeout,stalled,timeout" ] && ok "one that never stops thinking still fails" || no "task 4: $(state 4) $(kinds 4)"
t "always thinks"                                           # 5
wait_for 10 'grep -q "task 5 (w1) is stalled" "$tmp/events"' && "$bin" cancel 5 > /dev/null
wait_for 5 '[ "$(state 5)" = cancelled ]' && sleep 1 && ! pgrep -f "$(home_of w1)" > /dev/null && ok "a stalled task can be cancelled, leaving nothing running" || no "cancel: $(state 5)"
exit $fail
