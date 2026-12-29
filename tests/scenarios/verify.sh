#!/bin/sh
# agentNet checks the work itself (PLAN.md B4): a good diff passes, a bad
# one fails naming the failing test, a broken diff fails to apply, the test
# runs where it can't read logins or write the source repo, a check cut off
# by down runs again after up, and a test that fails runs again without the
# changes, which decides between failed and couldn't check. macOS only.
cd "$(dirname "$0")/../.." || exit 1
if [ "$(uname -s)" != "Darwin" ]; then echo "SKIP scenario/verify (needs macOS)"; exit 0; fi
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
trap '"$bin" down > /dev/null 2>&1; rm -rf "$tmp"' EXIT
fail=0
ok() { echo "PASS verify: $1"; }
no() { echo "FAIL verify: $1"; [ -f "$AGENTNET_HOME/service.log" ] && sed 's/^/  log: /' "$AGENTNET_HOME/service.log" | tail -4; fail=1; }
db() { sqlite3 "$AGENTNET_HOME/agentnet.db" "$1"; }
verdict() { db "SELECT verify FROM tasks WHERE id = $1"; }
wait_for() { i=0; while [ $i -lt $(( $1 * 10 )) ]; do if eval "$2"; then return 0; fi; sleep 0.1; i=$((i + 1)); done; return 1; }
for w in w1 w2; do
    "$bin" add $w --no-login > /dev/null
    h="$AGENTNET_HOME/boxes/$w"
    mkdir -p "$h/fixtures" "$h/.commandcode"; cp tests/fixtures/command-code/*.ndjson "$h/fixtures/"
    cp tests/fixtures/command-code/fake-command-code "$h/.local/bin/command-code"
    echo '{"token": "pretend-login"}' > "$h/.commandcode/auth.json"
done
db "UPDATE workers SET state = 'ready'"
at=@; repo="$tmp/repo"; git init -q "$repo"
echo "start" > "$repo/README.md"
printf 'test:\n\t@if grep -q good README.md; then echo "PASS readme_has_good"; else echo "FAIL readme_has_good"; exit 1; fi\n' > "$repo/Makefile"
git -C "$repo" add -A; git -C "$repo" -c user.name=t -c user.email="t${at}example.invalid" commit -q -m one
login="$(cd "$AGENTNET_HOME/boxes/w1" && pwd -P)/.commandcode/auth.json"
repo_real=$(cd "$repo" && pwd -P)

"$bin" task "fake:good" --repo "$repo" --test "make test" > /dev/null            # 1
"$bin" task "fake:bad" --repo "$repo" --test "make test" > /dev/null             # 2
"$bin" task "fake:good, no test" --repo "$repo" > /dev/null                      # 3
"$bin" task "fake:good" --repo "$repo" --test "cat $login" > /dev/null           # 4
"$bin" task "fake:good" --repo "$repo" --test "touch $repo_real/escaped" > /dev/null  # 5
"$bin" up --no-boss > /dev/null
wait_for 40 '[ -n "$(verdict 1)" ] && [ -n "$(verdict 2)" ] && [ -n "$(verdict 3)" ] && [ -n "$(verdict 4)" ] && [ -n "$(verdict 5)" ]' || no "all five checked"
verdict 1 | grep -q '^passed: make test' && ok "a good change passes" || { no "good change: $(verdict 1)"; }
verdict 2 | grep -q '^failed: make test exited' && verdict 2 | grep -q 'FAIL readme_has_good' && ok "a bad change fails, naming the failing test" || no "bad change: $(verdict 2)"
verdict 3 | grep -q '^skipped' && ok "no test command: skipped" || no "skipped: $(verdict 3)"
verdict 4 | grep -q "^couldn't check" && ! grep -q pretend-login "$AGENTNET_HOME/tasks/4/verify.log" && ok "the test can't read a worker's login" || no "login readable: $(verdict 4)"
verdict 5 | grep -q "^couldn't check" && [ ! -e "$repo/escaped" ] && ok "the test can't write the source repo" || no "source writable: $(verdict 5)"
[ "$(db "SELECT kind, count(*) FROM events WHERE kind LIKE 'verif%' GROUP BY kind ORDER BY kind" | tr '\n' ' ')" = "verified|1 verify-failed|1 verify-skipped|1 verify-unsure|2 " ] && ok "one event per verdict" || no "events: $(db "SELECT kind, count(*) FROM events WHERE kind LIKE 'verif%' GROUP BY kind")"

# a diff that no longer applies
printf 'diff --git a/README.md b/README.md\n--- a/README.md\n+++ b/README.md\n@@ -1 +1 @@\n-not what is there\n+x\n' > "$AGENTNET_HOME/tasks/1/changes.diff"
"$bin" verify 1 > "$tmp/out" 2>&1; grep -q "the diff doesn't apply" "$tmp/out" && ok "a broken diff fails to apply" || no "broken diff: $(cat "$tmp/out")"

# a check cut off by down runs again after up
"$bin" task "fake:good" --repo "$repo" --test "sleep 3; make test" > /dev/null   # 6
wait_for 20 '[ "$(db "SELECT state FROM tasks WHERE id = 6")" = done ]' || no "task 6 done"
sleep 0.5
"$bin" down > /dev/null
[ -z "$(verdict 6)" ] && ok "down leaves an interrupted check without a verdict" || no "interrupted check got: $(verdict 6)"
if ps -axo command= | grep -F "$AGENTNET_HOME/verify" | grep -v grep > /dev/null; then no "check processes left after down"; else ok "nothing of the check left running"; fi
"$bin" up --no-boss > /dev/null
wait_for 20 '[ -n "$(verdict 6)" ]' && verdict 6 | grep -q '^passed' && ok "the check runs again after up and passes" || no "rerun: $(verdict 6)"

# a test that fails runs again without the changes (the worker adds a line "bad")
line="--- the same test without the changes ---"
kind() { db "SELECT kind FROM events WHERE task_id = $1 AND kind LIKE 'verif%'"; }
only_bad='cat README.md; ! grep -q bad README.md'
both='cat README.md; exit 3'
port0="python3 -c \"import socket; socket.socket().bind(('127.0.0.1', 0))\""
no_base='mkdir -p "$HOME/base/in-the-way"; echo "FAIL no_base"; exit 3'
one_refusal="if grep -q bad README.md; then $port0; fi; exit 3"
"$bin" task "fake:bad" --repo "$repo" --test "$only_bad" > /dev/null             # 7
"$bin" task "fake:bad" --repo "$repo" --test "$both" > /dev/null                 # 8
"$bin" task "fake:good" --repo "$repo" --test "$port0" > /dev/null               # 9
"$bin" task "fake:good" --repo "$repo" --test "$no_base" > /dev/null             # 10
"$bin" task "fake:bad" --repo "$repo" --test "$one_refusal" > /dev/null          # 11
wait_for 40 '[ -n "$(verdict 7)" ] && [ -n "$(verdict 8)" ] && [ -n "$(verdict 9)" ] && [ -n "$(verdict 10)" ] && [ -n "$(verdict 11)" ]' || no "all five checked"
[ "$(verdict 7)" = "failed: $only_bad exited 1
start
bad" ] && [ "$(kind 7)" = verify-failed ] && ok "passes without the changes: a plain failure" || no "base passes: $(kind 7) $(verdict 7)"
[ "$(verdict 8)" = "failed: $both exited 3
It also fails without the changes, so look at what was already broken.
start
bad" ] && [ "$(kind 8)" = verify-failed ] && ok "fails without the changes too: failed, saying so" || no "base fails: $(kind 8) $(verdict 8)"
[ "$(cat "$AGENTNET_HOME/tasks/8/verify.log")" = "start
bad
$line
start" ] && ok "verify.log has the task's output, then the base's" || no "log: $(cat "$AGENTNET_HOME/tasks/8/verify.log")"
unsure="couldn't check: $port0 needs something the check's sandbox refuses, and fails the same way without the changes"
[ "$(verdict 9 | head -1)" = "$unsure" ] && verdict 9 | tail -1 | grep -qi 'operation not permitted' && [ "$(kind 9)" = verify-unsure ] && ok "refused by the sandbox both times: couldn't check" || no "refused: $(kind 9) $(verdict 9)"
"$bin" status | grep -qE '^9 +done +unsure ' && ok "status says unsure" || no "status: $("$bin" status | grep '^9 ')"
[ "$(verdict 10)" = "failed: $no_base exited 3
FAIL no_base" ] && [ "$(kind 10)" = verify-failed ] && ok "no clone without the changes: a plain failure" || no "no base: $(kind 10) $(verdict 10)"
verdict 11 | grep -qi 'operation not permitted' && verdict 11 | head -2 | tail -1 | grep -q '^It also fails without the changes' && [ "$(kind 11)" = verify-failed ] && ok "refused only with the changes: still failed" || no "one refusal: $(kind 11) $(verdict 11)"

# down during the run without the changes
"$bin" task "fake:bad" --repo "$repo" --test 'if grep -q bad README.md; then exit 1; fi; touch "$HOME/base-runs"; sleep 5' > /dev/null   # 12
wait_for 20 'ls "$AGENTNET_HOME"/verify/12-*/base-runs > /dev/null 2>&1' || no "task 12's second run"
"$bin" down > /dev/null
[ -z "$(verdict 12)" ] && [ -z "$(ls "$AGENTNET_HOME/verify")" ] && ok "down stops the second run too, without a verdict" || no "second run: $(verdict 12) $(ls "$AGENTNET_HOME/verify")"
if ps -axo command= | grep -F "$AGENTNET_HOME/verify" | grep -v grep > /dev/null; then no "the second run is left running after down"; else ok "nothing of the second run left running"; fi
"$bin" verify 9 > "$tmp/out" 2>&1; [ "$(head -1 "$tmp/out")" = "$unsure" ] && [ -z "$(ls "$AGENTNET_HOME/verify")" ] && ok "with no service, verify runs it twice too" || no "verify by hand: $(cat "$tmp/out")"
exit $fail
