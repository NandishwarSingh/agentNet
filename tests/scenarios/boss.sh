#!/bin/sh
# agentNet up starts the service, then becomes the boss: Claude Code with
# agentNet's MCP server, the boss's instructions and the user's whole
# environment (PLAN.md B7). A fake claude on PATH records how it was
# started. agentNet down ends both.
cd "$(dirname "$0")/../.." || exit 1
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
boss=""
trap '"$bin" down > /dev/null 2>&1; if [ -n "$boss" ]; then kill "$boss" 2>/dev/null; fi; rm -rf "$tmp"' EXIT
fail=0
ok() { echo "PASS boss: $1"; }
no() { echo "FAIL boss: $1"; fail=1; }
mkdir -p "$tmp/bin"
cat > "$tmp/bin/claude" <<FAKE
#!/bin/sh
for a in "\$@"; do printf '%s\n---\n' "\$a"; done > "$tmp/claude-args"
echo "\$BOSS_TEST_VAR \$HOME" > "$tmp/claude-env"
while true; do sleep 1; done
FAKE
chmod +x "$tmp/bin/claude"
export PATH="$tmp/bin:$PATH"
export BOSS_TEST_VAR=passed-through

"$bin" up > "$tmp/up.out" 2>&1 &
boss=$!
i=0; while [ ! -s "$tmp/claude-env" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
grep -q 'agentNet is running (pid' "$tmp/up.out" && ok "up started the service first" || no "service: $(cat "$tmp/up.out")"
[ -s "$tmp/claude-args" ] && ok "then became Claude Code" || no "claude wasn't started"
[ "$(ps -o pid= -p "$boss" | tr -d ' ')" = "$boss" ] && ok "in the same process (the pid up started with)" || no "boss pid"
grep -q -- '--mcp-config' "$tmp/claude-args" && grep -q "$AGENTNET_HOME/boss/mcp.json" "$tmp/claude-args" && ok "with agentNet's MCP config" || no "mcp config arg"
grep -q -- '--append-system-prompt' "$tmp/claude-args" && no "the instructions are given twice" || ok "the instructions come from the MCP server, not a second time from up"
grep -q '^mcp__agentNet$' "$tmp/claude-args" && ok "with agentNet's tools allowed" || no "allowed tools"
python3 -I -c "
import json, sys
c = json.load(open(sys.argv[1]))['mcpServers']['agentNet']
assert c['command'] == sys.argv[2] and c['args'] == ['mcp'] and c['env']['AGENTNET_HOME'] == sys.argv[3], c
" "$AGENTNET_HOME/boss/mcp.json" "$(cd "$(dirname "$bin")" && pwd -P)/agentNet" "$AGENTNET_HOME" && ok "the MCP config runs this agentNet on this state" || no "mcp.json"
grep -q "^passed-through $HOME\$" "$tmp/claude-env" && ok "the whole environment is passed on" || no "env: $(cat "$tmp/claude-env")"
"$bin" up > "$tmp/up2.out" 2>&1
grep -q "the boss is already running (pid $boss)" "$tmp/up2.out" && grep -q 'already running' "$tmp/up2.out" && ok "a second up starts neither again" || no "second up: $(cat "$tmp/up2.out")"
"$bin" down > "$tmp/down.out" 2>&1
grep -q "stopped the boss (pid $boss)" "$tmp/down.out" && grep -q 'stopped agentNet' "$tmp/down.out" && ok "down stops the boss and the service" || no "down: $(cat "$tmp/down.out")"
wait "$boss" 2>/dev/null
kill -0 "$boss" 2>/dev/null && no "boss still alive" || ok "the boss process is gone"
boss=""
"$bin" up --no-boss > "$tmp/nb.out" 2>&1 && grep -q 'agentNet is running' "$tmp/nb.out" && ! grep -q boss "$tmp/nb.out" && ok "up --no-boss starts only the service" || no "no-boss"
"$bin" down > /dev/null
exit $fail
