#!/bin/sh
# The Command Code runner (PLAN.md A12), against a fake command-code that
# replays recordings of the real one: a plain answer, a task with tool
# calls, a turn cap hit, a bad model, a hang, garbage lines, lines split
# across writes, and a run that ends without a result. macOS only.
cd "$(dirname "$0")/../.." || exit 1
if [ "$(uname -s)" != "Darwin" ]; then echo "SKIP scenario/runner (needs macOS)"; exit 0; fi
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
fail=0
"$bin" add w1 --no-login --model fake/model-1 --effort low > /dev/null || { echo "FAIL runner: add"; exit 1; }
home="$AGENTNET_HOME/boxes/w1"
mkdir -p "$home/fixtures"
cp tests/fixtures/command-code/*.ndjson "$home/fixtures/"
cp tests/fixtures/command-code/fake-command-code "$home/.local/bin/command-code"
expect() { # name, prompt, want exit (0/1), then grep patterns that must all appear
    name="$1"; prompt="$2"; want="$3"; shift 3
    "$bin" run w1 "$prompt" $RUN_FLAGS > "$tmp/out" 2>&1
    got=$?
    if [ "$want" = 0 ] && [ "$got" != 0 ]; then echo "FAIL runner: $name (exit $got)"; sed 's/^/  /' "$tmp/out" | head -6; fail=1; return; fi
    if [ "$want" != 0 ] && [ "$got" = 0 ]; then echo "FAIL runner: $name (should have failed)"; fail=1; return; fi
    for pat in "$@"; do
        if ! grep -q -- "$pat" "$tmp/out"; then echo "FAIL runner: $name (no \"$pat\")"; sed 's/^/  /' "$tmp/out" | head -8; fail=1; return; fi
    done
    echo "PASS runner: $name"
}
RUN_FLAGS=""
expect "plain answer"        "simple"   0 "outcome: done" "final text: hello from cc-c" "turns: 1, tool calls: 0" "tokens: 15490 in (5888 from cache), 21 out" "exit 0"
grep -q -- '--model' "$home/last-args" && grep -q 'fake/model-1' "$home/last-args" && grep -q -- '--effort' "$home/last-args" && grep -q -- '--output-format' "$home/last-args" \
    && echo "PASS runner: passes the worker's model, effort and json output" || { echo "FAIL runner: arguments"; cat "$home/last-args"; fail=1; }
expect "tool calls counted"  "tools"    0 "outcome: done" "turns: 2, tool calls: 2" "final text: hi"
expect "turn cap"            "cap"      1 "outcome: max-turns" "exit 8" "Reached maximum conversation turns"
expect "bad model"           "badmodel" 1 "outcome: failed" "exit 1" "unknown model"
expect "garbage lines skipped" "garbage" 0 "outcome: done" "final text: hello from cc-c"
expect "lines split across writes" "split" 0 "outcome: done" "final text: hello from cc-c" "tokens: 15490 in"
expect "no result line"      "noresult" 1 "outcome: failed" "exit 0"
RUN_FLAGS="--timeout 2"
start=$(date +%s)
expect "hang is killed at the timeout" "hang" 1 "outcome: timed-out"
took=$(( $(date +%s) - start ))
[ "$took" -le 6 ] && echo "PASS runner: timeout took ${took}s" || { echo "FAIL runner: timeout took ${took}s"; fail=1; }
sleep 1
# the fake's "hang" is a sleep 60 started from the test sandbox; nothing
# whose command line or working folder is in that sandbox may be left
if ps -axo command= | grep -F "$home" | grep -v grep > /dev/null || lsof -t +D "$home" > /dev/null 2>&1; then
    echo "FAIL runner: the hung run left processes behind"; fail=1
else
    echo "PASS runner: nothing left running after the timeout"
fi
RUN_FLAGS=""
"$bin" run w1 "simple" > "$tmp/out" 2>&1
log=$(sed -n 's/^events: //p' "$tmp/out")
grep -v '^{"type":"event","event":{"type":"message_update"' tests/fixtures/command-code/simple.ndjson > "$tmp/logged"
[ -f "$log" ] && cmp -s "$log" "$tmp/logged" && echo "PASS runner: the event log is the raw stream, without the repeats of a message so far" || { echo "FAIL runner: event log"; fail=1; }
exit $fail
