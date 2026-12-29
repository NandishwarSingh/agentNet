#!/bin/sh
# A worker added without a login becomes ready on its own once Command
# Code is logged in inside its sandbox; a task cancelled while it runs has
# its run stopped and frees the worker; ls keeps long models in their
# column. macOS only.
cd "$(dirname "$0")/../.." || exit 1
if [ "$(uname -s)" != "Darwin" ]; then echo "SKIP scenario/logins (needs macOS)"; exit 0; fi
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
export AGENTNET_LOGIN_CHECK_MS=300
trap '"$bin" down > /dev/null 2>&1; rm -rf "$tmp"' EXIT
fail=0
ok() { echo "PASS logins: $1"; }
no() { echo "FAIL logins: $1"; fail=1; }
db() { sqlite3 "$AGENTNET_HOME/agentnet.db" "$1"; }
wstate() { db "SELECT state FROM workers WHERE name = '$1'"; }
tstate() { db "SELECT state FROM tasks WHERE id = $1"; }
wait_for() { i=0; while [ $i -lt $(( $1 * 10 )) ]; do if eval "$2"; then return 0; fi; sleep 0.1; i=$((i + 1)); done; return 1; }
for w in w1 w2; do
    "$bin" add $w --no-login > "$tmp/add.out"
    h="$AGENTNET_HOME/boxes/$w"
    mkdir -p "$h/fixtures"; cp tests/fixtures/command-code/*.ndjson "$h/fixtures/"
    cp tests/fixtures/command-code/fake-command-code "$h/.local/bin/command-code"
done
grep -q 'marks it ready' "$tmp/add.out" && ok "add --no-login says the service will mark it ready" || no "add message: $(cat "$tmp/add.out")"
at=@; repo="$tmp/repo"; git init -q "$repo"; echo x > "$repo/README.md"
git -C "$repo" add -A; git -C "$repo" -c user.name=t -c user.email="t${at}example.invalid" commit -q -m one
"$bin" task "fake:good first" --repo "$repo" --worker w1 > /dev/null
"$bin" up --no-boss > /dev/null
sleep 2
[ "$(wstate w1)" = needs-login ] && [ "$(tstate 1)" = queued ] && ok "a worker that isn't logged in stays needs-login and gets no task" || no "w1 $(wstate w1), task 1 $(tstate 1)"
touch "$AGENTNET_HOME/boxes/w1/logged-in"
wait_for 5 '[ "$(wstate w1)" = ready ]' && ok "it's ready within seconds of logging in" || no "w1 still $(wstate w1)"
wait_for 10 '[ "$(tstate 1)" = done ]' && ok "and then runs its task" || no "task 1 $(tstate 1)"
grep -q 'worker w1 is logged in to Command Code: ready' "$AGENTNET_HOME/service.log" && ok "the service log says so" || no "log line"
[ "$(wstate w2)" = needs-login ] && ok "the other worker, still not logged in, stays needs-login" || no "w2 $(wstate w2)"
# cancel a running task
"$bin" task "fake:hang forever" --repo "$repo" --worker w1 > /dev/null
wait_for 10 '[ "$(tstate 2)" = running ]' || no "task 2 never ran"
mine="$(cd "$AGENTNET_HOME" && pwd -P)/boxes/w1/.local/bin/command-code"    # other tests may be running too
wait_for 10 'pgrep -f "$mine" > /dev/null' || no "its run isn't found"
sleep 1
"$bin" cancel 2 > /dev/null
wait_for 5 '! pgrep -f "$mine" > /dev/null' && ok "cancelling a running task stops its run" || no "the run is still going"
wait_for 5 '[ "$(db "SELECT kind FROM runs WHERE task_id = 2")" = cancelled ]' && ok "the run is recorded as cancelled" || no "runs: $(db "SELECT kind FROM runs WHERE task_id = 2")"
"$bin" task "fake:good next" --repo "$repo" --worker w1 > /dev/null
wait_for 10 '[ "$(tstate 3)" = done ]' && ok "the worker is free for the next task" || no "task 3 $(tstate 3)"
[ "$(tstate 2)" = cancelled ] && ok "the cancelled task stays cancelled" || no "task 2 $(tstate 2)"
"$bin" down > /dev/null
# a long model and effort keep their column
"$bin" add w3 --no-login --model deepseek/deepseek-v4.1-flash --effort high > /dev/null
"$bin" ls | grep '^w3' | grep -q 'deepseek/deepseek-v4.1-flash (high)  ' && ok "ls keeps a long model apart from the sandbox" || no "ls: $("$bin" ls | grep '^w3')"
exit $fail
