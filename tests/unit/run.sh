#!/bin/sh
# Compiles each tests/unit/<name>.simp, runs it, and compares its output
# with tests/unit/<name>.txt.
cd "$(dirname "$0")/../.." || exit 1
simplec=.toolchain/simple/simplec
mkdir -p build/unit
fail=0
total=0
for src in tests/unit/*.simp; do
    name=$(basename "$src" .simp)
    total=$((total + 1))
    if ! $simplec "$src" --link sqlite3 -o "build/unit/$name" > "build/unit/$name.build" 2>&1; then
        echo "FAIL unit/$name (compile error)"; sed 's/^/  /' "build/unit/$name.build" | head -5
        fail=$((fail + 1)); continue
    fi
    out=$("build/unit/$name" 2>&1)
    if [ "$out" = "$(cat "tests/unit/$name.txt" 2>/dev/null)" ]; then
        echo "PASS unit/$name"
    else
        echo "FAIL unit/$name (output differs)"
        printf '%s\n' "$out" | diff "tests/unit/$name.txt" - | head -10
        fail=$((fail + 1))
    fi
done
echo "unit: $((total - fail))/$total passed"
[ "$fail" -eq 0 ]
