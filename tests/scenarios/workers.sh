#!/bin/sh
# Adding, adopting, listing and removing workers (PLAN.md A11). Uses a fake
# command-code inside the sandboxes and a fake ps on PATH, so it doesn't
# depend on real logins or on what else runs on this Mac. macOS only.
cd "$(dirname "$0")/../.." || exit 1
if [ "$(uname -s)" != "Darwin" ]; then echo "SKIP scenario/workers (needs macOS)"; exit 0; fi
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
fail=0
pass() { echo "PASS workers: $1"; }
bad() { echo "FAIL workers: $1"; sed 's/^/  /' "$tmp/out" | head -4; fail=1; }
run() { "$bin" "$@" > "$tmp/out" 2>&1; }

# a fake ps that reports what $tmp/ps.out says is running
mkdir -p "$tmp/fakebin"
printf '#!/bin/sh\ncat "%s/ps.out" 2>/dev/null\n' "$tmp" > "$tmp/fakebin/ps"
chmod +x "$tmp/fakebin/ps"
export PATH="$tmp/fakebin:$PATH"
: > "$tmp/ps.out"

# old-style sandboxes: one logged in, one not
fake_cc='#!/bin/sh
case "$1" in
  status) if [ -f "$HOME/.commandcode/auth.json" ]; then echo "Authentication verified"; exit 0; fi; echo "Not logged in"; exit 1 ;;
  login) mkdir -p "$HOME/.commandcode" && echo "{}" > "$HOME/.commandcode/auth.json" && echo "logged in" ;;
esac'
for b in old1 old2; do
    mkdir -p "$tmp/Sandboxes/$b/.local/bin"
    printf '%s\n' "$fake_cc" > "$tmp/Sandboxes/$b/.local/bin/command-code"
    chmod +x "$tmp/Sandboxes/$b/.local/bin/command-code"
done
mkdir -p "$tmp/Sandboxes/old1/.commandcode" && echo '{}' > "$tmp/Sandboxes/old1/.commandcode/auth.json"

run ls && grep -q 'no workers yet' "$tmp/out" && pass "ls with none" || bad "ls with none"

echo "4242 1 command-code" > "$tmp/ps.out"
if run add cc1 --adopt "$tmp/Sandboxes/old1"; then bad "refuses while Command Code runs outside"; else grep -q 'pid 4242' "$tmp/out" && pass "refuses while Command Code runs outside (names pid 4242)" || bad "refusal names the pid"; fi
# a Command Code that agentNet's own service started (its parent chain
# reaches the service's pid) doesn't count
"$bin" tasks > /dev/null
sqlite3 "$AGENTNET_HOME/agentnet.db" "INSERT OR REPLACE INTO service (id, pid, started_at) VALUES (1, 7000, 0)"
printf '7000 1 agentNet\n7001 7000 sandbox-exec\n7002 7001 command-code\n' > "$tmp/ps.out"
run add cc0 --adopt "$tmp/Sandboxes/old1" && pass "agentNet's own running workers don't block adopting" || bad "own workers blocked adopting"
run rm cc0 > /dev/null
sqlite3 "$AGENTNET_HOME/agentnet.db" "DELETE FROM service"
: > "$tmp/ps.out"

run add cc1 --adopt "$tmp/Sandboxes/old1" --model deepseek/deepseek-v4.1-flash && grep -q 'adopted' "$tmp/out" && pass "adopts a logged-in sandbox" || bad "adopts a logged-in sandbox"
if run add cc2 --adopt "$tmp/Sandboxes/old2"; then bad "refuses a sandbox that isn't logged in"; else grep -q "isn't logged in" "$tmp/out" && pass "refuses a sandbox that isn't logged in" || bad "login refusal message"; fi
if run add cc3 --adopt "$tmp/Sandboxes/old1"; then bad "refuses a sandbox that's already a worker's"; else pass "refuses a sandbox that's already a worker's"; fi
if run add cc1 --adopt "$tmp/Sandboxes/old2"; then bad "refuses a taken name"; else pass "refuses a taken name"; fi
if run add cc4 --adopt "$tmp/Sandboxes/nope"; then bad "refuses a missing folder"; else pass "refuses a missing folder"; fi

run add w1 --no-login && grep -q 'agentNet login w1' "$tmp/out" && pass "new worker without logging in" || bad "new worker without logging in"

run ls
grep -q '^cc1 *ready *47800-47819 *deepseek/deepseek-v4.1-flash' "$tmp/out" && grep -q '(adopted)' "$tmp/out" && pass "ls shows the adopted worker" || bad "ls shows the adopted worker"
grep -q '^w1 *needs-login *47820-47839' "$tmp/out" && pass "ls shows the new worker needs a login" || bad "ls shows w1"

if run rm cc1 --purge; then bad "won't purge an adopted sandbox"; else [ -d "$tmp/Sandboxes/old1" ] && pass "won't purge an adopted sandbox" || bad "adopted sandbox survived"; fi
run rm cc1 && [ -d "$tmp/Sandboxes/old1/.commandcode" ] && pass "rm keeps the sandbox and its login" || bad "rm keeps the sandbox"
run rm w1 --purge && [ ! -d "$AGENTNET_HOME/boxes/w1" ] && pass "rm --purge deletes a sandbox agentNet made" || bad "rm --purge"
if run rm w1; then bad "rm of a missing worker fails"; else pass "rm of a missing worker fails"; fi
run add cc1 --adopt "$tmp/Sandboxes/old1" && pass "re-adopts after rm (login kept)" || bad "re-adopt"
exit $fail
