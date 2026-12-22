#!/bin/sh
# There was no limit on a collected diff: an unignored node_modules was read
# into the service's memory and saved.
name=big-diff
. "$(dirname "$0")/lib.sh"
worker w1 <<'CC'
#!/bin/sh
case "$2" in
    *tidy*) rm -rf node_modules; echo tidy >> README.md ;;
    *) mkdir node_modules; for i in 1 2 3 4 5 6 7 8; do head -c 8000000 /dev/urandom > node_modules/$i.bin; done ;;
esac
cat "$HOME/fixtures/simple.ndjson"
CC
db "UPDATE workers SET state = 'ready'"
make_repo "$tmp/repo"
"$bin" task "install things" --repo "$tmp/repo" > /dev/null
"$bin" up --no-boss > /dev/null
t0=$(date +%s)
wait_for 40 '[ "$(state 1)" = failed ] || [ "$(state 1)" = done ]'
took=$(( $(date +%s) - t0 ))
rss=$(ps -o rss= -p "$(db "SELECT pid FROM service")" | tr -d ' ')
[ "$(state 1)" = failed ] && db "SELECT result FROM tasks" | grep -q '^the changes are over 10 MB; are packages' && ok "64 MB of packages: failed, saying why (after $took s)" || no "task: $(state 1) $(db "SELECT result FROM tasks" | head -2)"
# it holds at most the 10 MB it reads and a few copies, however big the diff
[ "$rss" -lt 120000 ] && ok "without the service reading them all ($((rss / 1024)) MB in memory)" || no "service uses $((rss / 1024)) MB"
[ ! -f "$AGENTNET_HOME/tasks/1/changes.diff" ] && ok "no diff is saved" || no "saved $(wc -c < "$AGENTNET_HOME/tasks/1/changes.diff") bytes"
"$bin" answer 1 "tidy up" > /dev/null
wait_for 15 '[ "$(state 1)" = done ]' && grep -q '^+tidy' "$AGENTNET_HOME/tasks/1/changes.diff" && ok "sent back, the worker can fix it" || no "after the answer: $(state 1)"
exit $fail
