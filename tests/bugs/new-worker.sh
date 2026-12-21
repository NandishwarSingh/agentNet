#!/bin/sh
# A worker made with agentNet add (no --adopt) starts as needs-login, and
# nothing ever moves it to ready: not the login agentNet add runs (it
# execs into it), not "agentNet exec <name> command-code login" (what
# agentNet and the boss's worker_add tell the owner to run). So it never
# gets a task.
name=new-worker
. "$(dirname "$0")/lib.sh"
worker w1 <<'CC'
#!/bin/sh
case "$1" in
  login) mkdir -p "$HOME/.commandcode" && echo "{}" > "$HOME/.commandcode/auth.json"; exit 0 ;;
  status) [ -f "$HOME/.commandcode/auth.json" ] && echo "Authentication verified" && exit 0; exit 1 ;;
esac
cat "$HOME/fixtures/simple.ndjson"
CC
"$bin" exec w1 command-code login > /dev/null
"$bin" exec w1 command-code status | grep -q "Authentication verified" || no "the fake login didn't take"
make_repo "$tmp/repo"
"$bin" task "simple" --repo "$tmp/repo" > /dev/null
"$bin" up --no-boss > /dev/null
wait_for 15 '[ "$(state 1)" = done ]' && ok "a new worker gets tasks once it's logged in" || no "w1 is logged in but still $(db "SELECT state FROM workers WHERE name = 'w1'"); task 1 is $(state 1)"
exit $fail
