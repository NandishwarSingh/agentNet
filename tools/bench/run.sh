#!/bin/sh
# The phase D benchmark (PLAN.md D5): a batch of small tasks through
# agentNet with a headless Claude Code boss. It measures the boss's input
# tokens per merged task, check-ins that found nothing, and the time from a
# task's check to the boss's verdict. BENCHMARKS.md has the method.
#
#   tools/bench/run.sh --dry-run               fake workers, a cheap boss, 3 tasks
#   tools/bench/run.sh --state <dir> [opts]    real workers: that state's fleet
#
# Options:
#   --tasks N          how many of tools/bench/tasks.json (10; dry run 3)
#   --model M          the boss's model (Claude Code's default; dry run haiku)
#   --effort E         the boss's effort (Claude Code's default)
#   --boss-config C    isolated (default): only agentNet's MCP server and the
#                      boss's instructions; user: your own Claude Code
#                      settings, CLAUDE.md, hooks and MCP servers as well
#   --max-turns N      agentic turns per boss turn (40; dry run 12)
#   --turn-budget USD  cap on one boss turn (none; dry run 0.25)
#   --budget USD       stop when the boss has cost this much (none; dry run 1)
#   --timeout MIN      for the whole batch (120; dry run 10)
#   --out DIR          results folder (build/bench/<time>)
#   --keep             keep the scratch repo (and a dry run's state)
#   --claude PATH      the Claude Code to run as the boss (claude); with
#                      tools/bench/dryrun/fake-claude a dry run costs nothing
set -u
cd "$(dirname "$0")/../.." || exit 1
root=$(pwd)
bin="$root/build/agentNet"

dry=0; state=""; ntasks=""; model=""; effort=""; claude=claude; boss_config=isolated; max_turns=""; turn_budget=""; budget=""
timeout_min=""; out=""; keep=0
need() { [ $# -ge 2 ] && [ -n "$2" ] || { echo "run.sh: $1 needs a value" >&2; exit 2; }; }
while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run) dry=1; shift ;;
        --keep) keep=1; shift ;;
        --state) need "$@"; state="$2"; shift 2 ;;
        --tasks) need "$@"; ntasks="$2"; shift 2 ;;
        --model) need "$@"; model="$2"; shift 2 ;;
        --effort) need "$@"; effort="$2"; shift 2 ;;
        --claude) need "$@"; claude="$2"; shift 2 ;;
        --boss-config) need "$@"; boss_config="$2"; shift 2 ;;
        --max-turns) need "$@"; max_turns="$2"; shift 2 ;;
        --turn-budget) need "$@"; turn_budget="$2"; shift 2 ;;
        --budget) need "$@"; budget="$2"; shift 2 ;;
        --timeout) need "$@"; timeout_min="$2"; shift 2 ;;
        --out) need "$@"; out="$2"; shift 2 ;;
        -h|--help) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 0 ;;
        *) echo "run.sh: unknown option $1 (see --help)" >&2; exit 2 ;;
    esac
done
if [ $dry = 1 ] && [ -n "$state" ]; then echo "run.sh: a dry run makes its own state; leave out --state" >&2; exit 2; fi
if [ $dry = 0 ] && [ -z "$state" ]; then echo "run.sh: say which agentNet state's workers to use (--state <dir>), or --dry-run" >&2; exit 2; fi
case "$boss_config" in isolated|user) ;; *) echo "run.sh: --boss-config is isolated or user" >&2; exit 2 ;; esac
if [ $dry = 1 ]; then
    : "${ntasks:=3}" "${model:=haiku}" "${max_turns:=12}" "${turn_budget:=0.25}" "${budget:=1}" "${timeout_min:=10}"
else
    : "${ntasks:=10}" "${max_turns:=40}" "${turn_budget:=0}" "${budget:=0}" "${timeout_min:=120}"
fi
case "$claude" in */*) claude="$(cd "$(dirname "$claude")" && pwd)/$(basename "$claude")" ;; esac
for tool in "$claude" python3 git sqlite3; do
    command -v $tool > /dev/null || { echo "run.sh: $tool isn't on PATH" >&2; exit 1; }
done
make build/agentNet > /dev/null || exit 1

stamp=$(date -u +%Y%m%dT%H%M%SZ)
[ $dry = 1 ] && stamp="$stamp-dry"
: "${out:=$root/build/bench/$stamp}"
mkdir -p "$out" || exit 1
out=$(cd "$out" && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-bench.XXXXXX") || exit 1
repo="$tmp/repo"
started_service=0

if [ $dry = 1 ]; then
    AGENTNET_HOME="$tmp/state"
else
    [ -f "$state/agentnet.db" ] || { echo "run.sh: no agentNet state in $state" >&2; exit 1; }
    AGENTNET_HOME=$(cd "$state" && pwd)
fi
export AGENTNET_HOME

cleanup() {
    if [ $started_service = 1 ] && [ -n "${AGENTNET_HOME:-}" ]; then "$bin" down > /dev/null 2>&1; fi
    if [ $keep = 1 ]; then echo "kept: $tmp"; else rm -rf "$tmp"; fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# The scratch repo: the task files, one commit.
cp -R tools/bench/repo "$repo" || exit 1
printf '__pycache__/\n' > "$repo/.gitignore"
git -C "$repo" init -q
git -C "$repo" config user.name bench
git -C "$repo" config user.email bench@localhost
git -C "$repo" add -A
git -C "$repo" commit -q -m "Bench tasks" || exit 1

# The workers. A dry run makes two fake ones in its own state.
if [ $dry = 1 ]; then
    "$bin" set max-workers 2 > /dev/null || exit 1
    for w in w1 w2; do
        "$bin" add $w --no-login > /dev/null || exit 1
        h="$AGENTNET_HOME/boxes/$w"
        mkdir -p "$h/fixtures/solutions"
        cp tools/bench/dryrun/solutions/*.py "$h/fixtures/solutions/"
        echo t02 > "$h/fixtures/wrong-first"
        echo 3 > "$h/fixtures/work-seconds"
        cp tools/bench/dryrun/fake-command-code "$h/.local/bin/command-code"
        chmod +x "$h/.local/bin/command-code"
    done
    sqlite3 "$AGENTNET_HOME/agentnet.db" "UPDATE workers SET state = 'ready'"
fi
ready=$(sqlite3 "$AGENTNET_HOME/agentnet.db" "SELECT count(*) FROM workers WHERE state = 'ready'")
[ "$ready" -gt 0 ] || { echo "run.sh: no ready workers in $AGENTNET_HOME" >&2; exit 1; }

# The service: start it unless it's already running on this state, and
# then only stop it at the end if this script started it.
up=$("$bin" up --no-boss) || { echo "run.sh: $up" >&2; exit 1; }
case "$up" in *"already running"*) ;; *) started_service=1 ;; esac
echo "bench: $up"
echo "bench: $ready ready workers, $ntasks tasks, results in $out"

dryflag=""; [ $dry = 1 ] && dryflag="--dry-run"
python3 tools/bench/boss_loop.py --agentnet "$bin" --state "$AGENTNET_HOME" --repo "$repo" \
    --tasks-file tools/bench/tasks.json --count "$ntasks" --out "$out" \
    --instructions boss/instructions.md --claude "$claude" --model "$model" --effort "$effort" --boss-config "$boss_config" \
    --max-turns "$max_turns" --turn-budget "$turn_budget" --budget "$budget" --timeout "$timeout_min" $dryflag
loop=$?
[ $loop = 0 ] || { echo "run.sh: the boss loop failed (exit $loop)" >&2; exit $loop; }
echo
python3 tools/bench/report.py "$out"
