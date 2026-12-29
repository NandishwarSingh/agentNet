#!/bin/sh
# Checks that run at the same time each have test ports of their own, a
# check asked for by hand goes through the service, and nothing of a check
# is left behind. macOS only.
cd "$(dirname "$0")/../.." || exit 1
if [ "$(uname -s)" != "Darwin" ]; then echo "SKIP scenario/checks (needs macOS)"; exit 0; fi
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
trap '"$bin" down > /dev/null 2>&1; rm -rf "$tmp"' EXIT
fail=0
ok() { echo "PASS checks: $1"; }
no() { echo "FAIL checks: $1"; [ -f "$AGENTNET_HOME/service.log" ] && sed 's/^/  log: /' "$AGENTNET_HOME/service.log" | tail -4; fail=1; }
db() { sqlite3 "$AGENTNET_HOME/agentnet.db" "$1"; }
state() { db "SELECT state FROM tasks WHERE id = $1"; }
wait_for() { i=0; while [ $i -lt $(( $1 * 10 )) ]; do if eval "$2"; then return 0; fi; sleep 0.1; i=$((i + 1)); done; return 1; }
for w in w1 w2; do
    "$bin" add $w --no-login > /dev/null
    h="$AGENTNET_HOME/boxes/$w"
    mkdir -p "$h/fixtures"; cp tests/fixtures/command-code/*.ndjson "$h/fixtures/"
    cp tests/fixtures/command-code/fake-command-code "$h/.local/bin/command-code"
done
db "UPDATE workers SET state = 'ready'"
at=@; repo="$tmp/repo"; git init -q "$repo"; echo "start" > "$repo/README.md"
git -C "$repo" add -A; git -C "$repo" -c user.name=t -c user.email="t${at}example.invalid" commit -q -m one
listen="python3 -c 'import os,socket,time; s=socket.socket(); s.bind((\"127.0.0.1\", int(os.environ[\"TEST_PORT_LO\"]))); s.listen(); print(\"port\", s.getsockname()[1], flush=True); time.sleep(4)'"
"$bin" task "fake:good" --repo "$repo" --worker w1 --test "$listen" > /dev/null
"$bin" task "fake:good" --repo "$repo" --worker w2 --test "$listen" > /dev/null
"$bin" up --no-boss > /dev/null
wait_for 10 '[ "$(ls "$AGENTNET_HOME/verify" 2>/dev/null | wc -l | tr -d " ")" = 2 ]' && ok "two checks run at the same time" || no "checks: $(ls "$AGENTNET_HOME/verify")"
verdict() { db "SELECT verify FROM tasks WHERE id = $1"; }
wait_for 20 '[ -n "$(verdict 1)" ] && [ -n "$(verdict 2)" ]'
case "$(verdict 1)/$(verdict 2)" in passed*/passed*) ok "both can listen on their first test port" ;; *) no "verdicts: $(verdict 1) / $(verdict 2)" ;; esac
p1=$(cat "$AGENTNET_HOME/tasks/1/verify.log"); p2=$(cat "$AGENTNET_HOME/tasks/2/verify.log")
[ -n "$p1" ] && [ -n "$p2" ] && [ "$p1" != "$p2" ] && ok "which isn't the same one ($p1, $p2)" || no "ports: $p1, $p2"
"$bin" verify 1 > "$tmp/v1" 2>&1 & a=$!
"$bin" verify 2 > "$tmp/v2" 2>&1 & b=$!
wait $a && wait $b && grep -q '^passed' "$tmp/v1" && grep -q '^passed' "$tmp/v2" && ok "agentNet verify next to other checks passes too" || no "verify: $(cat "$tmp/v1" "$tmp/v2")"
[ "$(grep -c 'task 1: checking' "$AGENTNET_HOME/service.log")" = 2 ] && ok "and is run by the service" || no "not run by the service"
wait_for 5 '[ -z "$(ls "$AGENTNET_HOME/verify")" ]' && ok "the checks' folders are deleted" || no "left: $(ls "$AGENTNET_HOME/verify")"
"$bin" verify 1 > /dev/null 2>&1 & a=$!
wait_for 5 '[ -n "$(ls "$AGENTNET_HOME/verify")" ]'
"$bin" answer 1 "fake:followup more" > /dev/null
wait $a && no "verify of a task sent back passed" || ok "a check of a task that's sent back stops"
wait_for 20 '[ "$(state 1)" = done ] && [ -n "$(verdict 1)" ]' && ok "and the new work is checked" || no "after answer: $(state 1) $(verdict 1)"
"$bin" down > /dev/null
"$bin" verify 2 2>&1 | grep -q '^passed' && ok "with no service, verify checks by itself" || no "verify without the service"
exit $fail
