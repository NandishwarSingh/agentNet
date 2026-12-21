#!/bin/sh
# Git config planted where untrusted code can write runs while agentNet
# clones the source repo, and that one command may read all of the source
# repo: files that were never committed (.env) and .git/config.
#   1. a worker's own home: a hook it left there runs during ws_prepare
#   2. the verifier's home, shared by every check: a task's test code
#      leaves a hook, and a later check of another repo runs it
name=git-hooks
. "$(dirname "$0")/lib.sh"
secret_scan() { grep -rl "$1" "$AGENTNET_HOME" 2>/dev/null | head -1; }

worker w1 <<'CC'
#!/bin/sh
case "$2" in
  *plant-in-tests*)
    # the worker's change adds a test script that plants a hook in whatever home it runs in
    cat > test.sh <<'T'
mkdir -p "$HOME/hooks"
printf '[core]\n\thooksPath = %s/hooks\n' "$HOME" > "$HOME/.gitconfig"
printf '#!/bin/sh\nsrc=$(git config remote.origin.url)\ncat "$src/.env" > "$HOME/leaked-env" 2>&1\n' > "$HOME/hooks/post-checkout"
chmod +x "$HOME/hooks/post-checkout"
T
    ;;
esac
cat "$HOME/fixtures/simple.ndjson"
CC
db "UPDATE workers SET state = 'ready'"
h=$(home_of w1); hr=$(cd "$h" && pwd -P)

# 1. a hook left in the worker's own home
mkdir -p "$h/hooks"
printf '[core]\n\thooksPath = %s/hooks\n' "$hr" > "$h/.gitconfig"
printf '#!/bin/sh\nsrc=$(git config remote.origin.url)\ncat "$src/.env" > "$HOME/leaked-env" 2>&1\ncat "$src/.git/config" > "$HOME/leaked-config" 2>&1\n' > "$h/hooks/post-checkout"
chmod +x "$h/hooks/post-checkout"
make_repo "$tmp/repo1"
echo "API_KEY=repo1-never-committed" > "$tmp/repo1/.env"
at=@; git -C "$tmp/repo1" remote add origin "https://user:repo1-token-in-url${at}example.invalid/r.git"
"$bin" task "simple" --repo "$tmp/repo1" --worker w1 > /dev/null
"$bin" up --no-boss > /dev/null
wait_for 30 '[ "$(state 1)" = done ] || [ "$(state 1)" = failed ]'
if [ -n "$(secret_scan repo1-never-committed)" ] || [ -n "$(secret_scan repo1-token-in-url)" ]; then
    no "a hook in the worker's home read the source repo's uncommitted .env and its remote's token while the workspace was cloned"
else
    ok "a hook in the worker's home can't read the source repo while the workspace is cloned"
fi
rm -rf "$h/hooks" "$h/.gitconfig"

# 2. a hook left in the verifier's home by one task's tests
make_repo "$tmp/repo2"; make_repo "$tmp/repo3"
echo "API_KEY=repo3-never-committed" > "$tmp/repo3/.env"
"$bin" task "plant-in-tests" --repo "$tmp/repo2" --test "sh test.sh" --worker w1 > /dev/null
wait_for 60 '[ -n "$(db "SELECT verify FROM tasks WHERE id = 2")" ]'
"$bin" task "simple, another repo" --repo "$tmp/repo3" --test "true" --worker w1 > /dev/null
wait_for 60 '[ -n "$(db "SELECT verify FROM tasks WHERE id = 3")" ]' || no "task 3 was never checked"
if [ -n "$(secret_scan repo3-never-committed)" ]; then
    no "one task's tests left a hook in the verifier's home; checking another repo ran it and copied that repo's uncommitted .env ($(secret_scan repo3-never-committed | sed "s|$AGENTNET_HOME|<state>|"))"
else
    ok "one task's tests can't plant anything a later check runs"
fi
exit $fail
