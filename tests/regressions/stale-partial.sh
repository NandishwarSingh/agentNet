#!/bin/sh
# partial.diff, kept when a run is cut short, is never cleared. When the
# task later finishes and the boss sends it back to a different worker,
# that worker gets the old partial work and the old handoff note, and the
# finished changes (changes.diff) are dropped.
name=stale-partial
. "$(dirname "$0")/lib.sh"
export AGENTNET_RETRY_BASE_MS=600
for w in w1 w2; do
    worker $w <<'CC'
#!/bin/sh
if [ "$AGENTNET_WORKER" = w1 ] && [ ! -e "$HOME/crashed" ]; then
    touch "$HOME/crashed"; echo "partial-work" >> README.md; kill -9 $$
fi
[ "$AGENTNET_WORKER" = w1 ] && echo "finished-work" >> README.md
[ "$AGENTNET_WORKER" = w2 ] && cp README.md "$HOME/readme-at-start"
cat "$HOME/fixtures/simple.ndjson"
CC
done
db "UPDATE workers SET state = 'ready' WHERE name = 'w1'"
make_repo "$tmp/repo"
"$bin" task "edit the readme" --repo "$tmp/repo" > /dev/null
"$bin" up --no-boss > /dev/null
wait_for 30 '[ "$(state 1)" = done ]' || no "task 1 didn't finish"
grep -q '^+finished-work' "$(db "SELECT diff_path FROM tasks WHERE id = 1")" || no "task 1's diff lacks its finished work"
"$bin" rm w1 > /dev/null
db "UPDATE workers SET state = 'ready' WHERE name = 'w2'"
"$bin" answer 1 "also fix the typo" > /dev/null
w2=$(home_of w2)
wait_for 30 '[ -e "$w2/readme-at-start" ]' || no "w2 never started task 1"
grep -q finished-work "$w2/readme-at-start" && ok "the worker continuing a finished task starts from its finished changes" || no "w2 started from the old partial work: README was '$(tr '\n' ' ' < "$w2/readme-at-start")'"
exit $fail
