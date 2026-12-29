#!/bin/sh
# Runs the tests of projects, four at a time: the hook's against a git
# repository, and whole projects with stand-in workers (macOS only). Each
# has its own state folder.
cd "$(dirname "$0")/../.." || exit 1
if [ "$(uname -s)" != "Darwin" ]; then echo "SKIP team (needs macOS)"; exit 0; fi
{
    echo "tests/fixtures/team/test_fake_agent.py"
    for f in tests/team/test_*.py; do
        class=$(sed -n 's/^class \([A-Za-z]*\).*/\1/p' "$f" | head -1)
        if [ "$f" = tests/team/test_projects.py ]; then
            sed -n 's/^    def \(test_[a-z0-9_]*\).*/\1/p' "$f" | sed "s|^|$f $class.|"
        else
            echo "$f"
        fi
    done
} | xargs -P 4 -L 1 sh -c 'out=$(/usr/bin/python3 -I "$@" 2>&1) && echo "PASS team: $*" || { echo "FAIL team: $*"; printf "%s\n" "$out" | tail -30; exit 1; }' sh
