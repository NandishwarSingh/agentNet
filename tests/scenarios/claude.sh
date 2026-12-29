#!/bin/sh
# A Claude Code worker next to a Command Code one, with a fake claude that
# replays recordings of the real one: adding it, its login, what its sandbox
# and settings let it do, which tasks it gets, follow-ups, a plan limit, a
# lost login. macOS only.
cd "$(dirname "$0")/../.." || exit 1
if [ "$(uname -s)" != "Darwin" ]; then echo "SKIP scenario/claude (needs macOS)"; exit 0; fi
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state" AGENTNET_LOGIN_CHECK_MS=300 AGENTNET_RETRY_BASE_MS=300
trap '"$bin" down > /dev/null 2>&1; rm -rf "$tmp"' EXIT
fail=0
ok() { echo "PASS claude: $1"; }
no() { echo "FAIL claude: $1"; [ -f "$AGENTNET_HOME/service.log" ] && sed 's/^/  log: /' "$AGENTNET_HOME/service.log" | tail -6; fail=1; }
db() { sqlite3 "$AGENTNET_HOME/agentnet.db" "$1"; }
state() { db "SELECT state FROM tasks WHERE id = $1"; }
wstate() { db "SELECT state FROM workers WHERE name = '$1'"; }
by() { db "SELECT worker FROM tasks WHERE id = $1"; }
wait_for() { i=0; while [ $i -lt $(( $1 * 10 )) ]; do if eval "$2"; then return 0; fi; sleep 0.1; i=$((i + 1)); done; return 1; }

# Claude Code is wherever the user's PATH finds it, outside any folder a
# sandbox may read
mkdir -p "$tmp/tools" "$tmp/mine"
cp tests/fixtures/claude/fake-claude "$tmp/tools/claude"; echo secret > "$tmp/tools/secret"
export PATH="$tmp/tools:$PATH"
at=@; repo="$tmp/repo"; git init -q "$repo"; echo "start" > "$repo/README.md"
git -C "$repo" add -A; git -C "$repo" -c user.name=t -c user.email="t${at}example.invalid" commit -q -m one

"$bin" add c1 --kind claude --model opus --effort xhigh --no-login > "$tmp/add.out" 2>&1
grep -q 'agentNet login c1' "$tmp/add.out" && ok "add --kind claude says how to log it in" || no "add: $(cat "$tmp/add.out")"
c="$AGENTNET_HOME/boxes/c1"; mkdir -p "$c/claude-fixtures"; cp tests/fixtures/claude/*.ndjson "$c/claude-fixtures/"
"$bin" add w1 --no-login > /dev/null
w="$AGENTNET_HOME/boxes/w1"; mkdir -p "$w/fixtures"; cp tests/fixtures/command-code/*.ndjson "$w/fixtures/"
cp tests/fixtures/command-code/fake-command-code "$w/.local/bin/command-code"; touch "$w/logged-in"
"$bin" ls | grep '^c1' | grep -q 'claude opus (xhigh)' && ok "ls shows what it runs" || no "ls: $("$bin" ls)"
"$bin" add c2 --kind claude --adopt "$tmp/mine" > "$tmp/adopt.out" 2>&1; [ $? = 1 ] && grep -q 'only a Command Code sandbox can be adopted' "$tmp/adopt.out" && ok "adopting for Claude Code is refused" || no "adopt: $(cat "$tmp/adopt.out")"
"$bin" add c2 --kind gpt > "$tmp/kind.out" 2>&1; [ $? = 2 ] && grep -q 'no such kind of worker: gpt' "$tmp/kind.out" && ok "an unknown kind is a usage error" || no "kind: $(cat "$tmp/kind.out")"
PATH=/usr/bin:/bin HOME="$tmp/mine" "$bin" add c2 --kind claude --no-login > "$tmp/none.out" 2>&1
if [ -e /opt/homebrew/bin/claude ] || [ -e /usr/local/bin/claude ]; then echo "SKIP claude: without Claude Code installed (it's in a system folder here)"
else [ "$(db "SELECT count(*) FROM workers WHERE name = 'c2'")" = 0 ] && grep -q "Claude Code isn't installed" "$tmp/none.out" && ok "without Claude Code installed there's no worker" || no "none: $(cat "$tmp/none.out")"; fi

"$bin" up --no-boss > /dev/null
"$bin" task "fake:good named" --repo "$repo" --worker c1 --test "grep -q good README.md" > /dev/null    # 1
wait_for 5 '[ "$(wstate w1)" = ready ]'; sleep 1
[ "$(wstate c1)" = needs-login ] && [ "$(state 1)" = queued ] && ok "not logged in, it gets no task" || no "c1 $(wstate c1), task 1 $(state 1)"
"$bin" login c1 > "$tmp/login.out" 2>&1
grep -q 'fake login' "$tmp/login.out" && grep -q '"loggedIn": true' "$tmp/login.out" && ok "agentNet login runs its login and shows the account" || no "login: $(cat "$tmp/login.out")"
wait_for 5 '[ "$(wstate c1)" = ready ]' && grep -q 'worker c1 is logged in to Claude Code: ready' "$AGENTNET_HOME/service.log" && ok "then the service marks it ready" || no "c1 $(wstate c1)"
wait_for 20 'db "SELECT verify FROM tasks WHERE id = 1" | grep -q "^passed"' && ok "it does the task and the check passes" || no "task 1: $(state 1), $(db "SELECT verify FROM tasks WHERE id = 1")"
db "SELECT detail FROM events WHERE task_id = 1 AND kind = 'done'" | grep -q '3 turns, 3 tool calls, 51644 tokens in, 401 out, claude 2.1.357; 1 file(s) changed' && ok "its turns, tokens and version are recorded, its own settings file isn't a change" || no "detail: $(db "SELECT detail FROM events WHERE task_id = 1 AND kind = 'done'")"

args=$(tr '\n' ' ' < "$c/claude-args")
miss=""; for a in "--output-format stream-json" "--strict-mcp-config" "--setting-sources  --settings" "--dangerously-skip-permissions" "--model opus" "--effort xhigh"; do case "$args" in *"$a"*) ;; *) miss="$miss [$a]" ;; esac; done
[ -z "$miss" ] && ok "it runs with its model and effort, without the repo's MCP servers or its home's settings" || no "missing:$miss"
real=$(cd "$c" && pwd -P); miss=""
for f in "" /agentnet /agentnet/tasks /agentnet/tasks/1; do for n in CLAUDE.md CLAUDE.local.md ".claude/**"; do case "$args" in *"\"$real$f/$n\""*) ;; *) miss="$miss [$f/$n]" ;; esac; done; done
case "$args" in *"/tasks/1/repo/"*) miss="$miss [the repo's own are left out too]" ;; esac
[ -z "$miss" ] && ok "instructions an earlier task left above the repo aren't read, the repo's own are" || no "missing:$miss"
miss=""
for v in "ENABLE_CLAUDEAI_MCP_SERVERS=false" "CLAUDE_CODE_DISABLE_AUTO_MEMORY=1" "DISABLE_AUTOUPDATER=1" "CLAUDE_CODE_TMPDIR=$real/.tmp" "HOME=$real"; do grep -qxF "$v" "$c/claude-env" || miss="$miss [$v]"; done
[ -z "$miss" ] && ok "the account's connectors, memory and updates are off" || no "missing:$miss"
grep -q "AGENTNET_HOME\|$tmp/mine" "$c/claude-env" && no "something of the user's environment got in" || ok "nothing of the user's environment gets in"
"$bin" exec c1 claude auth status > "$tmp/exec.out" 2>&1 && grep -q '"loggedIn": true' "$tmp/exec.out" && ok "exec finds claude" || no "exec: $(cat "$tmp/exec.out")"
"$bin" exec c1 cat "$tmp/tools/secret" > "$tmp/secret.out" 2>&1; grep -q secret "$tmp/secret.out" && ! grep -q "not permitted" "$tmp/secret.out" && no "it can read next to the program" || ok "its sandbox reads the program, not what's next to it"
"$bin" exec c1 sh -c "echo x >> '$tmp/tools/claude'" > /dev/null 2>&1; cmp -s "$tmp/tools/claude" tests/fixtures/claude/fake-claude && ok "and can't change the program" || no "the program was changed"

# which tasks it gets
for n in 2 3 4; do "$bin" task "fake:good any $n" --repo "$repo" > /dev/null; done
wait_for 20 '[ "$(db "SELECT count(*) FROM tasks WHERE id IN (2, 3, 4) AND state = '"'done'"'")" = 3 ]'
[ "$(by 2) $(by 3) $(by 4)" = "w1 w1 w1" ] && ok "tasks that name no worker go to the Command Code one" || no "2: $(by 2), 3: $(by 3), 4: $(by 4)"

"$bin" answer 1 "fake:followup please" > /dev/null
wait_for 20 '[ "$(state 1)" = done ]'
grep -qx -- '--resume' "$c/claude-args" && grep -qx 'claude-session-2' "$c/claude-args" && grep -q 'followup-saw-previous' "$AGENTNET_HOME/tasks/1/changes.diff" && ok "an answer continues the same conversation" || no "answer: $(state 1), $(tr '\n' ' ' < "$c/claude-args" | cut -c1-200)"

"$bin" task "fake:cap" --repo "$repo" --worker c1 > /dev/null         # 5
"$bin" task "fake:badmodel" --repo "$repo" --worker c1 > /dev/null    # 6
wait_for 20 '[ "$(state 5) $(state 6)" = "failed failed" ]'
db "SELECT result FROM tasks WHERE id = 5" | grep -q '^max-turns.*Reached maximum number of turns' && ok "a turn cap fails the task as one" || no "task 5: $(db "SELECT result FROM tasks WHERE id = 5")"
db "SELECT result FROM tasks WHERE id = 6" | grep -q 'issue with the selected model' && ok "a bad model fails it with Claude Code's reason" || no "task 6: $(db "SELECT result FROM tasks WHERE id = 6")"

# a lost login
rm "$c/claude-logged-in"
"$bin" task "fake:loggedout" --repo "$repo" --worker c1 > /dev/null   # 7
wait_for 10 '[ "$(wstate c1)" = needs-login ]' && ok "a lost login takes the worker back to needs-login" || no "c1 $(wstate c1)"
sleep 1; [ "$(state 7)" = queued ] && ok "its task waits" || no "task 7 $(state 7)"
"$bin" events --since 0 --once | grep -q "worker c1 is down: it isn't logged in to Claude Code any more, run agentNet login c1" && ok "the boss hears what to do" || no "events: $("$bin" events --since 0 --once | tail -2)"
"$bin" login c1 > /dev/null 2>&1
wait_for 20 '[ "$(state 7)" = done ]' && [ "$(by 7)" = c1 ] && ok "logged in again, it goes on" || no "task 7 $(state 7)"
"$bin" task "fake:expired" --repo "$repo" --worker c1 > /dev/null     # 8
wait_for 20 '[ "$(state 8)" = failed ]' && db "SELECT result FROM tasks WHERE id = 8" | grep -q 'could not be refreshed' && ok "a login that keeps failing fails the task instead of going round" || no "task 8 $(state 8)"
wait_for 5 '[ "$(wstate c1)" = ready ]'

# the plan's limit
"$bin" task "fake:limit" --repo "$repo" --worker c1 --model opus --effort xhigh > /dev/null    # 9
wait_for 20 '[ "$(wstate c1)" = paused ]' || no "c1 $(wstate c1)"
s=$(( $(db "SELECT paused_until FROM workers WHERE name = 'c1'") / 1000 - $(date +%s) )); [ $s -ge 7150 ] && [ $s -le 7202 ] && ok "a plan limit pauses it until the time in Claude Code's event" || no "paused for $s s"
wait_for 20 '[ "$(state 9)" = done ]' && [ "$(by 9)" = w1 ] && ! grep -qx opus "$w/last-args" && ok "the task goes to the other worker, without a model it doesn't have" || no "task 9 $(state 9) by $(by 9): $(tr '\n' ' ' < "$w/last-args" | tail -c 200)"

db "UPDATE workers SET state = 'ready', paused_until = 0 WHERE name = 'c1'"
"$bin" task "fake:good" --repo "$repo" --worker c1 --model opus --effort xhigh > /dev/null    # 10
wait_for 20 '[ "$(state 10)" = done ]'; wait_for 10 '[ -n "$(db "SELECT verify FROM tasks WHERE id = 10")" ]'
db "UPDATE tasks SET session = '' WHERE id = 10"    # as when its worker is gone
"$bin" answer 10 "again" > /dev/null
wait_for 20 '[ "$(state 10)" = done ]' && [ "$(by 10)" = w1 ] && ! grep -qxE 'opus|xhigh' "$w/last-args" && [ -z "$(db "SELECT model || effort FROM tasks WHERE id = 10")" ] && ok "answered, it can go on with the other kind of worker, on that one's own model" || no "task 10 $(state 10) by $(by 10): $(tr '\n' ' ' < "$w/last-args" | tail -c 200)"

# only Claude Code workers left
db "UPDATE workers SET state = 'paused', paused_until = $(( ($(date +%s) + 1800) * 1000 )) WHERE name = 'w1'"
"$bin" task "fake:good last" --repo "$repo" --model vendor/big --effort low > /dev/null    # 11
"$bin" rm w1 > /dev/null
wait_for 20 '[ "$(state 11)" = done ]' && [ "$(by 11)" = c1 ] && ok "with no other kind of worker it takes any task" || no "task 11 $(state 11)"
grep -qx opus "$c/claude-args" && grep -qx xhigh "$c/claude-args" && ! grep -qxE 'vendor/big|low' "$c/claude-args" && ok "on its own model, not the one meant for Command Code" || no "args: $(tr '\n' ' ' < "$c/claude-args" | tail -c 300)"
grep -q 'task 11 on c1: its model and effort were chosen for Command Code, so it runs on this worker.s own' "$AGENTNET_HOME/service.log" && ok "and the log says so" || no "log"
"$bin" add c2 --kind claude --no-login > /dev/null
db "UPDATE workers SET state = 'paused', paused_until = $(( ($(date +%s) + 86400) * 1000 )) WHERE name = 'c1'"
mkdir -p "$AGENTNET_HOME/boxes/c2/claude-fixtures" && cp tests/fixtures/claude/*.ndjson "$AGENTNET_HOME/boxes/c2/claude-fixtures/"
"$bin" login c2 > /dev/null 2>&1
"$bin" task "fake:good" --repo "$repo" --worker c1 --model haiku > /dev/null    # 12
wait_for 20 '[ "$(state 12)" = done ]' && [ "$(by 12)" = c2 ] && ok "with only Claude Code workers, a task for a paused one goes to another" || no "task 12 $(state 12) by $(by 12)"
grep -qx haiku "$AGENTNET_HOME/boxes/c2/claude-args" && ok "and keeps its model" || no "args: $(tr '\n' ' ' < "$AGENTNET_HOME/boxes/c2/claude-args" | tail -c 300)"
"$bin" task "fake:hang" --repo "$repo" > /dev/null    # 13
wait_for 10 '[ "$(state 13)" = running ]'; sleep 1
"$bin" down > /dev/null
pgrep -f "$tmp/tools/claude" > /dev/null && no "down left claude running" || ok "down stops its run"
exit $fail
