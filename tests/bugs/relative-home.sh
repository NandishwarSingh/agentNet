#!/bin/sh
# With AGENTNET_HOME set to a relative path, the service's state paths
# resolve against its working folder, and the service changes into a
# worker's home before every sandboxed command. From then on it reads and
# writes "state/tasks/<id>/..." inside that worker's home: the log is
# lost, diffs aren't saved, and a symlink the worker plants there makes
# agentNet (outside any sandbox) write the diff to a file of the worker's
# choosing.
name=relative-home
. "$(dirname "$0")/lib.sh"
worker w1 < tests/fixtures/command-code/fake-command-code
db "UPDATE workers SET state = 'ready'"
make_repo "$tmp/repo"
h=$(home_of w1)
mkdir -p "$h/state/tasks/1"; echo "the user's file" > "$tmp/victim"
ln -s "$tmp/victim" "$h/state/tasks/1/changes.diff"
cd "$tmp" || exit 1
export AGENTNET_HOME=state
"$bin" task "fake:edit" --repo "$tmp/repo" > /dev/null
"$bin" up --no-boss > /dev/null
wait_for 20 '[ "$(db "SELECT state FROM tasks WHERE id = 1")" = done ]' || no "task 1 didn't finish"
[ "$(cat "$tmp/victim")" = "the user's file" ] && ok "agentNet doesn't write through a symlink in the worker's home" || no "agentNet wrote task 1's diff through a symlink the worker planted, to a file outside its sandbox"
[ -f "$tmp/state/tasks/1/changes.diff" ] && ok "the diff is saved in the state folder" || no "the diff isn't in the state folder (diff_path '$(db "SELECT diff_path FROM tasks WHERE id = 1")')"
grep -q 'task 1 on w1: done' "$tmp/state/service.log" && ok "the service log has the task's end" || no "the service log stops after the task started"
exit $fail
