#!/bin/sh
# Queuing, listing and cancelling tasks from the command line (PLAN.md B1).
# No sandbox needed, so this runs on Linux too.
cd "$(dirname "$0")/../.." || exit 1
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
fail=0
ok() { echo "PASS tasks: $1"; }
no() { echo "FAIL tasks: $1"; sed 's/^/  /' "$tmp/out" | head -4; fail=1; }
run() { "$bin" "$@" > "$tmp/out" 2>&1; }

git init -q "$tmp/repo"
at=@
email="t${at}example.invalid"
git -C "$tmp/repo" -c user.name=t -c user.email="$email" commit -q --allow-empty -m one
first=$(git -C "$tmp/repo" rev-parse HEAD)
git -C "$tmp/repo" -c user.name=t -c user.email="$email" commit -q --allow-empty -m two
head=$(git -C "$tmp/repo" rev-parse HEAD)
"$bin" add w2 --no-login > /dev/null

run tasks && grep -q '^no tasks' "$tmp/out" && ok "none at first" || no "none at first"
run task "add a README" --repo "$tmp/repo" --test "make test" && grep -q "queued task 1 for any worker" "$tmp/out" && grep -q "at $(echo $head | cut -c1-12)" "$tmp/out" && ok "queues at HEAD by default" || no "queues at HEAD"
run task "fix the bug" --repo "$tmp/repo" --base "$first" --worker w2 && grep -q "queued task 2 for w2" "$tmp/out" && ok "queues for a named worker at a given commit" || no "named worker"
if run task "x" --repo "$tmp/repo" --worker nobody; then no "refuses an unknown worker"; else ok "refuses an unknown worker"; fi
if run task "x" --repo "$tmp/repo" --base no-such-ref; then no "refuses a missing commit"; else grep -q "no commit no-such-ref" "$tmp/out" && ok "refuses a missing commit" || no "missing commit message"; fi
if run task "x" --repo "$tmp"; then no "refuses a folder that isn't a repo"; else ok "refuses a folder that isn't a repo"; fi
if run task --repo "$tmp/repo"; then no "refuses no instructions"; else ok "refuses no instructions"; fi
run tasks && grep -q "^1 *queued *- *$(echo $head | cut -c1-12) *add a README" "$tmp/out" && grep -q "^2 *queued *(w2) *$(echo $first | cut -c1-12) *fix the bug" "$tmp/out" && ok "lists both" || no "lists both"
run cancel 2 && run tasks --state cancelled && grep -q "^2 *cancelled" "$tmp/out" && ok "cancels, and lists by state" || no "cancel"
if run cancel 2; then no "can't cancel twice"; else ok "can't cancel twice"; fi
if run cancel 99; then no "no such task"; else ok "no such task"; fi
exit $fail
