#!/bin/sh
# A fresh workspace per task (PLAN.md B3): a clone at the base commit in the
# worker's home, the changes collected as a diff that applies to the base,
# and the two attacks that matter: a symlink planted where the workspace
# goes, and reading the source repo during the run. macOS only.
cd "$(dirname "$0")/../.." || exit 1
if [ "$(uname -s)" != "Darwin" ]; then echo "SKIP scenario/workspace (needs macOS)"; exit 0; fi
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
trap '"$bin" down > /dev/null 2>&1; rm -rf "$tmp"' EXIT
fail=0
ok() { echo "PASS workspace: $1"; }
no() { echo "FAIL workspace: $1"; [ -f "$AGENTNET_HOME/service.log" ] && sed 's/^/  log: /' "$AGENTNET_HOME/service.log" | tail -4; fail=1; }
db() { sqlite3 "$AGENTNET_HOME/agentnet.db" "$1"; }
state() { db "SELECT state FROM tasks WHERE id = $1"; }
wait_for() { i=0; while [ $i -lt $(( $1 * 10 )) ]; do if eval "$2"; then return 0; fi; sleep 0.1; i=$((i + 1)); done; return 1; }
for w in w1 w2; do
    "$bin" add $w --no-login > /dev/null
    h="$AGENTNET_HOME/boxes/$w"
    mkdir -p "$h/fixtures"; cp tests/fixtures/command-code/*.ndjson "$h/fixtures/"
    cp tests/fixtures/command-code/fake-command-code "$h/.local/bin/command-code"
done
db "UPDATE workers SET state = 'ready'"
at=@; repo="$tmp/repo"; git init -q "$repo"
c() { git -C "$repo" -c user.name=t -c user.email="t${at}example.invalid" commit -q -m "$1"; }
echo "first" > "$repo/README.md"; git -C "$repo" add -A; c one; base1=$(git -C "$repo" rev-parse HEAD)
echo "second" > "$repo/README.md"; git -C "$repo" add -A; c two; base2=$(git -C "$repo" rev-parse HEAD)
repo_real=$(cd "$repo" && pwd -P)

"$bin" task "fake:edit change the readme" --repo "$repo" --worker w1 > /dev/null
"$bin" task "fake:edit change the readme" --repo "$repo" --base "$base1" --worker w2 > /dev/null
"$bin" up --no-boss > /dev/null
wait_for 20 '[ "$(state 1)$(state 2)" = donedone ]' && ok "both tasks done" || no "both tasks done"
ws1="$AGENTNET_HOME/boxes/w1/agentnet/tasks/1/repo"; ws2="$AGENTNET_HOME/boxes/w2/agentnet/tasks/2/repo"
[ "$(cat "$AGENTNET_HOME/boxes/w1/last-cwd")" = "$(cd "$ws1" && pwd -P)" ] && ok "the worker ran inside its task's clone" || no "worker cwd"
[ "$(git -C "$ws1" rev-parse HEAD)" = "$base2" ] && [ "$(git -C "$ws2" rev-parse HEAD)" = "$base1" ] && ok "each clone is at its task's base commit" || no "clone bases"
[ "$ws1" != "$ws2" ] && ok "no two tasks share a folder" || no "shared folder"
git -C "$ws1" remote | grep -q . && no "the clone still points at the source" || ok "the clone doesn't point back at the source repo"
d1=$(db "SELECT diff_path FROM tasks WHERE id = 1")
[ -f "$d1" ] && grep -q '^+changed by the worker' "$d1" && grep -q 'added.txt' "$d1" && ok "the diff has the edit and the new file" || no "diff content"
grep -q '.commandcode' "$d1" && no "Command Code's own files are in the diff" || ok "Command Code's own files (.commandcode/) stay out of the diff"
db "SELECT result FROM tasks WHERE id = 1" | grep -q 'hello from cc-c' && db "SELECT detail FROM events WHERE task_id = 1 AND kind = 'done'" | grep -q '2 file(s) changed' && ok "the result and the files-changed count are recorded" || no "result and count"
git clone -q "$repo" "$tmp/check" && git -C "$tmp/check" checkout -q "$base2" && git -C "$tmp/check" apply --check "$d1" && ok "the diff applies to a fresh clone at the base" || no "diff applies"
d2=$(db "SELECT diff_path FROM tasks WHERE id = 2")
grep -q '^ first' "$d2" && ! grep -q 'second' "$d2" && ok "the older-base task's diff is against its own base" || no "diff base for task 2"

# The worker can't read the source repo during its run.
echo "$repo_real" > "$AGENTNET_HOME/boxes/w1/source-path"
"$bin" task "fake:readsrc" --repo "$repo" --worker w1 > /dev/null
wait_for 20 '[ "$(state 3)" = done ]' && [ "$(cat "$AGENTNET_HOME/boxes/w1/read-source.result")" = denied ] && ok "the worker can't read the source repo while it works" || no "source repo readable during the run"

# A symlink where the workspace goes can't send the clone outside the home.
mkdir -p "$tmp/outside"
mkdir -p "$AGENTNET_HOME/boxes/w2/agentnet/tasks"
ln -s "$tmp/outside" "$AGENTNET_HOME/boxes/w2/agentnet/tasks/4"
"$bin" task "fake:simple" --repo "$repo" --worker w2 > /dev/null
wait_for 20 '[ "$(state 4)" = failed ] || [ "$(state 4)" = done ]'
[ -z "$(ls -A "$tmp/outside")" ] && ok "a planted symlink didn't let the clone write outside the home" || no "clone wrote through the symlink: $(ls "$tmp/outside")"
"$bin" down > /dev/null
exit $fail
