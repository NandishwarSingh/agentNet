#!/bin/sh
# Routes: a name for a kind of task that picks its model, effort and worker.
# From the command line and from the boss's tools. Nothing runs a worker, so
# this needs no sandbox and no service.
cd "$(dirname "$0")/../.." || exit 1
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
export AGENTNET_HOME_PROGRAMS=1
export AGENTNET_HOME="$tmp/state"
export AGENTNET_AUTOSTART=0   # queueing a task would start the service
trap 'rm -rf "$tmp"' EXIT
fail=0
ok() { echo "PASS routes: $1"; }
no() { echo "FAIL routes: $1"; fail=1; }
db() { sqlite3 "$AGENTNET_HOME/agentnet.db" "$1"; }
at=@
git init -q "$tmp/repo" && echo x > "$tmp/repo/README.md" && git -C "$tmp/repo" add -A &&
    git -C "$tmp/repo" -c user.name=t -c user.email="t${at}example.invalid" commit -q -m one
"$bin" tasks > /dev/null   # makes the database
db "INSERT INTO workers (name, sandbox, created_at, updated_at, port_lo, kind) VALUES
    ('w1', '$tmp/w1', 1, 1, 47800, 'command-code'), ('w2', '$tmp/w2', 1, 1, 47820, 'command-code'), ('c1', '$tmp/c1', 1, 1, 47840, 'claude')"
task() { "$bin" task "do it" --repo "$tmp/repo" "$@" 2>&1; }
last() { db "SELECT want_worker || '|' || model || '|' || effort FROM tasks ORDER BY id DESC LIMIT 1"; }
is() { # name, wanted row, task options
    n="$1"; want="$2"; shift 2; out=$(task "$@")
    [ "$(last)" = "$want" ] && ok "$n" || no "$n: got $(last), $out"
}
refused() { # name, wanted words, task options
    n="$1"; want="$2"; shift 2; before=$(db "SELECT count(*) FROM tasks"); out=$(task "$@")
    [ "$(db "SELECT count(*) FROM tasks")" = "$before" ] && echo "$out" | grep -q -- "$want" && ok "$n" || no "$n: $out"
}

refused "a route has to exist" 'no route called review; make one with' --route review
"$bin" set route.review "vendor/big high" > /dev/null && "$bin" set route.hard "@c1 opus xhigh" > /dev/null &&
    "$bin" set route.small "vendor/tiny low @w2" > /dev/null && "$bin" set route.old "x/y" > /dev/null && "$bin" set route.old "" > /dev/null || no "set"
[ "$("$bin" get routes)" = "hard = @c1 opus xhigh
review = vendor/big high
small = vendor/tiny low @w2" ] && ok "get routes lists them, without an emptied one" || no "get routes: $("$bin" get routes)"
"$bin" set route.review "one two three" > /dev/null 2>&1; [ $? = 2 ] && [ "$("$bin" get route.review)" = "route.review = vendor/big high" ] && ok "a bad route isn't kept" || no "bad route"
"$bin" set 'route.a b' "x/y" > /dev/null 2>&1; [ $? = 2 ] && ok "a route's name is one word" || no "route name"

is "a route picks the model and effort, for any worker" "|vendor/big|high" --route review
task --route review | grep -q 'for any worker (review: vendor/big high)' && ok "and the answer says so" || no "message"
is "a route can name the worker" "c1|opus|xhigh" --route hard
"$bin" set route.mine "@c1" > /dev/null; task --route mine | grep -q 'for c1 (mine): ' && [ "$(last)" = "c1||" ] && ok "with only a worker, its own model is used" || no "worker only: $(last)"
"$bin" set route.mine "" > /dev/null
is "what the task says itself wins" "w1|vendor/tiny|max" --route small --worker w1 --effort max
is "without a route nothing changes" "w1||" --worker w1
refused "a Claude model isn't sent to a Command Code worker" 'opus is a Claude Code model, and w1 runs Command Code' --route hard --worker w1
refused "nor the other way round" 'vendor/big is a Command Code model, and c1 runs Claude Code' --route review --worker c1
refused "nor without a route" 'vendor/big is a Command Code model, and c1 runs Claude Code' --model vendor/big --worker c1
refused "nor to any worker" 'opus is a Claude Code model, and a task for any worker goes to Command Code' --model opus
is "unless the task names a model" "c1|sonnet|high" --route review --worker c1 --model sonnet
refused "an unknown route lists the real ones" 'no route called reviews; there.s hard = @c1 opus xhigh, review = ' --route reviews
db "DELETE FROM workers WHERE name = 'w2'"
refused "a route to a worker that's gone says so" 'the route small names the worker w2' --route small

"$bin" set route.bad "@c1 vendor/big" > "$tmp/out" 2>&1; [ $? = 2 ] && grep -q 'vendor/big is a Command Code model, and c1 runs Claude Code' "$tmp/out" && [ "$("$bin" get route.bad)" = "route.bad = " ] && ok "a route with a mismatched worker and model isn't kept" || no "set route.bad: $(cat "$tmp/out")"
"$bin" set route.deep "@c1 high" > /dev/null
is "a route can be a worker and an effort, with its own model" "c1||high" --route deep
db "INSERT INTO workers (name, sandbox, created_at, updated_at, port_lo, kind) VALUES ('c2', '$tmp/c2', 1, 1, 47860, 'claude')"
db "DELETE FROM workers WHERE name = 'c1'"
refused "with the route's worker gone, its Claude model still isn't for Command Code" 'opus is a Claude Code model, and w1 runs' --route hard --worker w1
is "but it is for another Claude worker" "c2|opus|xhigh" --route hard --worker c2
db "DELETE FROM workers WHERE kind = 'command-code'"
refused "with only Claude workers left, a Command Code route has nowhere to go" 'vendor/big is a Command Code model, and a task for any worker goes to Claude Code' --route review
is "and a Claude model can go to any worker" "|opus|xhigh" --model opus --effort xhigh

db "INSERT INTO workers (name, sandbox, created_at, updated_at, port_lo, kind) VALUES ('w1', '$tmp/w1', 1, 1, 47800, 'command-code')"
call() { printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}' \
    '{"jsonrpc":"2.0","method":"notifications/initialized"}' "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"$1\",\"arguments\":$2}}" | "$bin" mcp 2>/dev/null | tail -1; }
call worker_list '{}' | grep -q 'route review = vendor/big high' && ok "the boss's worker_list shows the routes" || no "worker_list: $(call worker_list '{}')"
call task_create "{\"instructions\":\"x\",\"repo\":\"$tmp/repo\",\"route\":\"review\"}" > /dev/null
[ "$(last)" = "|vendor/big|high" ] && ok "and task_create takes one" || no "task_create: $(last)"
db "DELETE FROM workers"
call worker_list '{}' | grep -q '"text":"no workers.nroute ' && ok "with no workers it says so before the routes" || no "worker_list: $(call worker_list '{}')"
exit $fail
