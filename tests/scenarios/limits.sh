#!/bin/sh
# The limit on workers running at once (PLAN.md C5): with max-workers 1
# only one task runs even though two workers are free, and raising it takes
# effect without a restart. macOS only.
cd "$(dirname "$0")/../.." || exit 1
if [ "$(uname -s)" != "Darwin" ]; then echo "SKIP scenario/limits (needs macOS)"; exit 0; fi
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
trap '"$bin" down > /dev/null 2>&1; rm -rf "$tmp"' EXIT
fail=0
ok() { echo "PASS limits: $1"; }
no() { echo "FAIL limits: $1"; fail=1; }
db() { sqlite3 "$AGENTNET_HOME/agentnet.db" "$1"; }
running() { db "SELECT count(*) FROM tasks WHERE state = 'running'"; }
wait_for() { i=0; while [ $i -lt $(( $1 * 10 )) ]; do if eval "$2"; then return 0; fi; sleep 0.1; i=$((i + 1)); done; return 1; }
for w in w1 w2; do
    "$bin" add $w --no-login > /dev/null
    h="$AGENTNET_HOME/boxes/$w"
    mkdir -p "$h/fixtures"; cp tests/fixtures/command-code/*.ndjson "$h/fixtures/"
    cp tests/fixtures/command-code/fake-command-code "$h/.local/bin/command-code"
done
db "UPDATE workers SET state = 'ready'"
"$bin" set max-workers 1 | grep -q 'max-workers = 1' && ok "set max-workers 1" || no "set"
at=@; repo="$tmp/repo"; git init -q "$repo"; echo x > "$repo/README.md"
git -C "$repo" add -A; git -C "$repo" -c user.name=t -c user.email="t${at}example.invalid" commit -q -m one
"$bin" task "fake:hang one" --repo "$repo" > /dev/null
"$bin" task "fake:hang two" --repo "$repo" > /dev/null
"$bin" up --no-boss > /dev/null
wait_for 10 '[ "$(running)" = 1 ]' || no "nothing started"
most=0; i=0
while [ $i -lt 30 ]; do n=$(running); [ "$n" -gt "$most" ] && most=$n; sleep 0.1; i=$((i + 1)); done
[ "$most" = 1 ] && ok "one task at a time with two free workers" || no "saw $most running"
"$bin" set max-workers 2 > /dev/null
wait_for 10 '[ "$(running)" = 2 ]' && ok "raising the limit starts the second without a restart" || no "second didn't start"
"$bin" get max-workers | grep -q 'max-workers = 2' && ok "get shows the new value" || no "get"
"$bin" down > /dev/null
exit $fail
