#!/bin/sh
# Builds the Simple compiler at the commit in toolchain/simple.ref into
# .toolchain/simple, and does nothing when that commit is already built.
set -eu
cd "$(dirname "$0")/.."
ref="$(tr -d ' \n' < toolchain/simple.ref)"
dir=.toolchain/simple
if [ -x "$dir/simplec" ] && [ "$(cat "$dir/.built-ref" 2>/dev/null)" = "$ref" ]; then
    exit 0
fi
url="${SIMPLE_REPO:-https://github.com/NandishwarSingh/simple-lang.git}"
rm -rf "$dir"
mkdir -p "$dir"
git -C "$dir" init -q
git -C "$dir" fetch -q --depth 1 "$url" "$ref"
git -C "$dir" checkout -q FETCH_HEAD
make -C "$dir" -s simplec
echo "$ref" > "$dir/.built-ref"
echo "simplec built at ${ref%"${ref#???????}"}"
