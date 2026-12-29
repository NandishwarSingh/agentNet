#!/bin/sh
# Worker sandboxes (PLAN.md A10): each worker has its own home, test ports
# and nothing else. macOS only (sandbox-exec); elsewhere it says SKIP.
cd "$(dirname "$0")/../.." || exit 1
if [ "$(uname -s)" != "Darwin" ]; then echo "SKIP scenario/sandbox (needs macOS)"; exit 0; fi
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
srv=""
trap 'if [ -n "$srv" ]; then kill "$srv" 2>/dev/null; wait "$srv" 2>/dev/null; fi; rm -rf "$tmp"' EXIT
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
fail=0
check() { # name, expected (yes/no), command...
    name="$1"; want="$2"; shift 2
    # output goes through a pipe: the sandbox may not write to a file outside it
    ( "$@" 2>&1; echo $? > "$tmp/rc" ) | cat > "$tmp/out"
    if [ "$(cat "$tmp/rc")" = 0 ]; then got=yes; else got=no; fi
    if [ "$got" = "$want" ]; then echo "PASS sandbox: $name"; else echo "FAIL sandbox: $name (wanted $want)"; sed 's/^/  /' "$tmp/out" | head -3; fail=1; fi
}
"$bin" add w1 --no-login > /dev/null && "$bin" add w2 --no-login > /dev/null || { echo "FAIL sandbox: add"; exit 1; }
echo mine > "$AGENTNET_HOME/boxes/w1/marker"
echo secret > "$AGENTNET_HOME/boxes/w2/marker"
x() { "$bin" exec "$@"; }
check "reads its own home"            yes x w1 -- /bin/sh -c 'test "$(cat marker)" = mine'
check "writes its own home"           yes x w1 -- /usr/bin/touch made-here
check "can't read another worker"     no  x w1 -- /bin/cat "$AGENTNET_HOME/boxes/w2/marker"
check "can't list the worker homes"   no  x w1 -- /bin/ls "$AGENTNET_HOME/boxes"
check "can't read agentNet's state"   no  x w1 -- /bin/cat "$AGENTNET_HOME/agentnet.db"
check "can't read the user's home"    no  x w1 -- /bin/ls "$HOME"
check "can't write outside its home"  no  x w1 -- /usr/bin/touch "$tmp/escape"
check "own test ports in its env"     yes x w1 -- /bin/sh -c 'test "$TEST_PORT_LO-$TEST_PORT_HI" = 47800-47819'
check "next worker gets the next ports" yes x w2 -- /bin/sh -c 'test "$TEST_PORT_LO-$TEST_PORT_HI" = 47820-47839'
check "starts in its home"            yes x w1 -- /bin/sh -c 'test "$PWD" = "$HOME"'
check "reaches the internet"          yes x w1 -- /usr/bin/curl -sf -m 10 -o /dev/null https://example.com
python3 -I -m http.server 47805 --bind 127.0.0.1 > /dev/null 2>&1 &
srv=$!
sleep 1
check "reaches its own test port"     yes x w1 -- /usr/bin/curl -sf -m 3 -o /dev/null http://127.0.0.1:47805/
check "can't reach another's port"    no  x w2 -- /usr/bin/curl -sf -m 3 -o /dev/null http://127.0.0.1:47805/
check "can't reach other local ports" no  x w1 -- /usr/bin/curl -sf -m 3 -o /dev/null http://127.0.0.1:7/
exit $fail
