#!/bin/sh
# Runs build/agentNet with each tests/cli/<name>.args (one argument per
# line) and checks its output against <name>.out and its exit code
# against <name>.code.
cd "$(dirname "$0")/.." || exit 1
bin=build/agentNet
# never the real state: get-default would otherwise read (and create) ~/.agentnet
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
export AGENTNET_HOME="$tmp/state"
trap 'rm -rf "$tmp"' EXIT
fail=0
total=0
for args in tests/cli/*.args; do
    name=$(basename "$args" .args)
    total=$((total + 1))
    set --
    while IFS= read -r a || [ -n "$a" ]; do set -- "$@" "$a"; done < "$args"
    out=$("$bin" "$@" 2>&1)
    code=$?
    want_code=$(cat "tests/cli/$name.code" 2>/dev/null || echo 0)
    if [ "$out" != "$(cat "tests/cli/$name.out")" ]; then
        echo "FAIL $name (output differs)"
        printf '%s\n' "$out" | diff "tests/cli/$name.out" - | head -10
        fail=$((fail + 1))
    elif [ "$code" != "$want_code" ]; then
        echo "FAIL $name (exit $code, wanted $want_code)"
        fail=$((fail + 1))
    else
        echo "PASS $name"
    fi
done
echo "$((total - fail))/$total passed"
[ "$fail" -eq 0 ]
