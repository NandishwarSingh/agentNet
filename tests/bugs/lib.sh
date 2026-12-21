# Shared setup for the tests in tests/bugs, sourced after setting $name.
# Each test there proves a defect found in review: it fails while the
# defect is there and passes once it's fixed (then it can move to
# tests/scenarios). macOS only, like the scenarios.
cd "$(dirname "$0")/../.." || exit 1
if [ "$(uname -s)" != "Darwin" ]; then echo "SKIP bugs/$name (needs macOS)"; exit 0; fi
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
export AGENTNET_HOME="$tmp/state"
pids=""
extra_cleanup() { :; }
cleanup() {
    extra_cleanup
    for p in $pids; do kill "$p" 2>/dev/null; wait "$p" 2>/dev/null; done
    "$bin" down > /dev/null 2>&1
    rm -rf "$tmp"
}
trap cleanup EXIT
fail=0
ok() { echo "PASS bugs/$name: $1"; }
no() { echo "FAIL bugs/$name: $1"; fail=1; }
db() { sqlite3 "$AGENTNET_HOME/agentnet.db" "$1"; }
state() { db "SELECT state FROM tasks WHERE id = $1"; }
wait_for() { i=0; while [ $i -lt $(( $1 * 10 )) ]; do if eval "$2"; then return 0; fi; sleep 0.1; i=$((i + 1)); done; return 1; }
# worker <name>: add it with the recordings, and its command-code read from stdin
worker() {
    "$bin" add "$1" --no-login > /dev/null || { echo "FAIL bugs/$name: add $1"; exit 1; }
    h="$AGENTNET_HOME/boxes/$1"
    mkdir -p "$h/fixtures"; cp tests/fixtures/command-code/*.ndjson "$h/fixtures/"
    cat > "$h/.local/bin/command-code"; chmod +x "$h/.local/bin/command-code"
}
home_of() { echo "$AGENTNET_HOME/boxes/$1"; }
# make_repo <path>: a git repo with one commit
make_repo() {
    at=@; git init -q "$1"; echo x > "$1/README.md"
    git -C "$1" add -A; git -C "$1" -c user.name=t -c user.email="t${at}example.invalid" commit -q -m one
}
