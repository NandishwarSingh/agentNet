#!/bin/sh
# agentNet rm --purge deletes the worker's home from outside the sandbox
# with remove_tree, which checks each folder and lists it later by path.
# Nothing stops the worker's processes first (a run's background
# processes outlive it), so one still running in the home can swap a
# folder for a symlink after the check and remove_tree deletes through it.
name=purge-race
. "$(dirname "$0")/lib.sh"
printf '#!/bin/sh\nexit 0\n' | worker w1
h=$(home_of w1)
mkdir -p "$tmp/victim" "$h/p/d"; : > "$h/p/d/x"
for i in $(seq 1 20); do echo keep > "$tmp/victim/file$i"; done
for i in $(seq 1 3000); do : > "$h/p/z$i"; done
victim=$(cd "$tmp/victim" && pwd -P)
# a process left in the sandbox: once d has been checked and the files
# after it are going, d becomes a symlink to a folder outside
"$bin" exec w1 -- /bin/sh -c 'cd p && while [ -e z1 ]; do :; done; mv d d.moved && ln -s "$1" d' sh "$victim" > /dev/null 2>&1 &
pids="$pids $!"
sleep 1
"$bin" rm w1 --purge > /dev/null 2>&1
left=$(ls "$tmp/victim" | wc -l | tr -d ' ')
[ "$left" = 20 ] && ok "purging a sandbox deletes nothing outside it" || no "rm --purge deleted $((20 - left)) of 20 files in a folder outside the sandbox"
exit $fail
