#!/bin/sh
# Plants each kind of private data in a scratch repository and checks that
# tools/privacy_check.sh catches it, then checks a clean repository passes.
# The planted strings are built at run time so this file stays clean itself.
cd "$(dirname "$0")/../.." || exit 1
check="$(pwd)/tools/privacy_check.sh"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
fail=0
plant() {
    name="$1"; file="$2"; content="$3"
    r="$tmp/$name"; mkdir -p "$r"; git -C "$r" init -q
    mkdir -p "$(dirname "$r/$file")"; printf '%s\n' "$content" > "$r/$file"
    git -C "$r" add -A
    if sh "$check" "$r" > "$tmp/$name.out" 2>&1; then
        echo "FAIL privacy/$name (not caught)"; fail=1
    else
        echo "PASS privacy/$name"
    fi
}
u="Us""ers"; at="@"
plant home     notes.md   "see /$u/someone/Projects/x"
plant email    notes.md   "mail me: someone${at}example.com"
plant token    config.sh  "TOKEN=gh""p_$(printf 'a%.0s' $(seq 1 36))"
plant key      key.txt    "-----BEGIN OPENSSH PRIVATE"" KEY-----"
plant login    .commandcode/auth.json '{"x": 1}'
r="$tmp/clean"; mkdir -p "$r"; git -C "$r" init -q; printf 'nothing to see\n' > "$r/a.md"; git -C "$r" add -A
if sh "$check" "$r" > /dev/null 2>&1; then echo "PASS privacy/clean"; else echo "FAIL privacy/clean (false alarm)"; fail=1; fi
if sh "$check" > "$tmp/self.out" 2>&1; then echo "PASS privacy/this-repo"; else echo "FAIL privacy/this-repo"; cat "$tmp/self.out"; fail=1; fi
exit "$fail"
