# Benchmarks

Phase D's gate in [PLAN.md](PLAN.md) compares agentNet with the setup it
replaces: run a 10-task batch through it and measure what the boss costs and
how fast it answers. `tools/bench/run.sh` runs that batch and
`tools/bench/report.py` turns the run into the numbers below.

The real run on 2026-12-22 met all three numbers: 68,162 boss input tokens
per merged task, no empty check-ins, and 11 seconds from check to verdict.
Its tasks are much smaller than most of what the old setup did, so read the
comparison as "the boss's overhead is gone", not as a like-for-like speedup.

## Projects: a shared branch, separate copies, or one worker (2026-12-29)

The question: does it help workers to share a branch and hear about each
other's changes while they work? The job is marshmallow from Commit0, a Python
library with the bodies of 70 functions taken out (some helpers are gone
entirely) and 1,229 tests that say what they should do. Every worker is Command
Code with DeepSeek V4.1 Flash at effort high.

| Way of working | Tests passing | Time | Tokens in | Tokens out |
|---|---|---|---|---|
| Three workers on a shared branch (a project) | 1,229 | 16.2 min | 26.6 M | 263 k |
| Three workers on separate copies, diffs put together at the end | 0; 958 with two files filled in | 34.1 min | 29.1 M | 354 k |
| One worker | 1,229 | 56.1 min | 20.6 M | 248 k |

No conflict had to be fixed by hand in any of them.

Separate copies got 0 because a class in a file that no part covered was
incomplete, and nothing loads without it. On the shared branch a worker ran into
that, asked, and added it for everybody. On separate copies each worker finished
its own files, and none could see that the whole didn't work. With that file
and one more taken from the shared-branch run, 958 pass. Most of the rest fail on
one helper that one worker called and another was expected to have written.

One worker got everything right too, and used the fewest tokens. So on a job this
size, sharing a branch buys time, not better code.

Read these with care:

- One run each, on one library. DeepSeek may have seen marshmallow in training,
  the same for all three.
- The times aren't like for like. The one worker lost its connection four times
  and started reading again each time (agentNet has since learned to go on with
  the same conversation). One of the separate workers hit the 30-minute limit of
  a task on its own, which cost it about 4 minutes. The shared-branch run had
  neither.
- The one worker found the library's manual in the repository and read it. None
  of the others did.
- The project's first test couldn't pass on the unfinished library. agentNet said
  so, and it was changed two minutes in.

### A change that lands under a worker

`tools/bench/planted.py` has a real worker read a module and wait. A stand-in
teammate then lands a change to it: another name, order of arguments or unit.
Half the changes land only once the worker is on its way to write. The result
counts when it fits the module as it is now.

| Worker | Results that fit |
|---|---|
| Command Code, DeepSeek V4.1 Flash | 25 of 25 |
| Claude Code, Opus | 20 of 20 |

Raw results: [tools/bench/results/2026-12-29-projects.json](tools/bench/results/2026-12-29-projects.json).
M5 MacBook Air, 16 GB, macOS 26.5.2, Command Code 1.100.1, Claude Code 2.1.358. To run it again:

```sh
mkdir bench && cd bench
python3 ../tools/bench/commit0.py prepare marshmallow marshmallow
python3 ../tools/bench/arms.py marshmallow team w1,w2,w3
python3 ../tools/bench/arms.py marshmallow apart w1,w2,w3
python3 ../tools/bench/arms.py marshmallow solo w1
python3 ../tools/bench/planted.py w1 --runs 5
```

## The boss's overhead: what is measured

Boss input tokens per merged task. The boss is a Claude Code session run
headless (`claude -p --output-format stream-json`). Every API call it makes
counts with all of its input: uncached input, cache reads and cache writes,
over every turn of the batch, Claude Code's own side calls included. The
total is divided by the number of the batch's tasks whose diff ended up in
the repo. Merged is checked with git, not taken from the boss's word: a task
counts when its saved diff reverse-applies cleanly to the final commit
(`git apply --reverse --check` against HEAD's tree), and a task queued twice
counts once.

Check-ins that found nothing: boss turns started by anything other than an
agentNet event line. The boss loop only ever starts a turn for the planning
prompt or for lines printed by `agentNet events`, so this is zero by
construction, the same way it is in agentNet, where the boss only hears event
lines. What a run does show is that the batch finished without any other kind
of wake-up, how many event turns did nothing (no task_result, task_answer,
task_cancel, git apply or git commit), and how many status or list calls the
boss made to look around.

Median time from check to verdict. It starts at the `at` of the events row
(verified, verify-failed or verify-skipped) behind the line that says a task
passed or failed its check, and ends at the boss's first decision on that
task after it: sent back (the task's "answered by the boss" event), cancelled,
or applied (the first commit that contains the task's diff; commit times are
whole seconds). Every check counts, so a task that fails once and then passes
gives two. A check that never gets a verdict counts as infinitely slow, so
the median can't hide it. The report also gives the time from the worker's own
done to the verdict, which includes agentNet's check, because the old setup's
"done" was the worker saying so in the chat.

### The baseline

From PLAN.md's "Why rebuild": the old setup's busiest day, 2026-12-21, about
24 hours with three workers and 81 delivered tasks.

- The boss read about 1.64 billion tokens, about 20 million per delivered
  task. The gate is half of that: 10 million or less.
- 316 timed check-ins, most ending in "nothing changed", used 27.5% of the
  boss's input. The gate is zero.
- Median time from a worker's done to the boss's verdict: 6, 17 and 36
  minutes for the three workers. The gate is under 5 minutes.

PLAN.md doesn't split the 1.64 billion into uncached input and cache reads,
and the analysis behind it isn't in this repo. A day's total that size only
makes sense with cache reads in it, which is how report.py counts. If the
baseline turns out to leave them out, compare it with the uncached and cache
write figures in the report's details instead.

## Results

### 2026-12-22: 10 tasks

Boss: Claude Code on claude-opus-5-6.

agentNet 0.1.0, Claude Code 2.1.354, boss config isolated, base db82e3c85b40. Run stopped: settled: no task queued, running or waiting for its check, and no event line left.

| | This run | Old setup, 2026-12-21 | Gate |
|---|---|---|---|
| Boss input tokens per merged task | 68,162 (681,615 over 10 of 10 merged) | about 20 million (1.64 billion over 81 delivered) | 10 million or less |
| Check-ins that found nothing | 0 | 316 timed check-ins, most found nothing | 0 |
| Median time from check to verdict | 11 s (10 checks, 0 without a verdict) | 6, 17, 36 min, per worker | under 5 min |

Against the gate: tokens per merged task met, check-ins met, time to verdict met.

Details:

- Boss input 681,615: 56 uncached, 651,693 cache reads, 29,866 cache writes; 6,626 output tokens; 21 API calls in 7 boss turns; $0.5020 at list price.
- Turns: 1 to plan the batch, 6 woken by 10 event lines, 0 by anything else. 0 event turns ended without reading, applying or answering anything; 0 status or list calls in all.
- From the worker's done to the verdict, which includes agentNet's own check: median 11 s. The check itself took a median 0.1 s.
- Workers: 10 runs, 682,615 input tokens. Whole batch: 84 s.

Each check and its verdict:

- t01 (task 7): passed its check, applied after 16 s
- t02 (task 8): passed its check, applied after 13 s
- t03 (task 9): passed its check, applied after 11 s
- t04 (task 10): passed its check, applied after 11 s
- t05 (task 11): passed its check, applied after 9 s
- t06 (task 12): passed its check, applied after 5 s
- t07 (task 13): passed its check, applied after 10 s
- t08 (task 14): passed its check, applied after 7 s
- t09 (task 15): passed its check, applied after 12 s
- t10 (task 16): passed its check, applied after 6 s

The three workers ran Command Code with deepseek/deepseek-v4.1-flash. This is
the report from `tools/bench/run.sh --model opus --budget 20`, unedited.

What it doesn't show:

- The tasks are ten small functions with their tests already written. The old
  setup's 81 tasks were real project work, many of them far bigger, and its
  boss also wrote the tasks, reviewed code and talked to the owner. Part of
  the difference in tokens is that, not agentNet.
- Every task passed on the first try, so nothing was sent back. The dry run
  below has one round trip.
- The boss ran isolated, without the owner's own config, which costs more on
  every call (see below).
- It's one run.

### Dry run, 2026-12-21: 3 tasks, fake workers (not a result)

This is the report from `tools/bench/run.sh --dry-run`, unedited. The fake
workers copied in reference solutions, so it shows that the scripts, their
numbers and their stop condition work end to end with a real Claude Code boss
on haiku. It says nothing about agentNet's workers or about a strong boss's
review, and it doesn't count against the gate.

> agentNet 0.1.0, Claude Code 2.1.354, boss config isolated, base 54fd76fa7850. Run stopped: settled: no task queued, running or waiting for its check, and no event line left.
>
> | | This run | Old setup, 2026-12-21 | Gate |
> |---|---|---|---|
> | Boss input tokens per merged task | 114,164 (342,491 over 3 of 3 merged) | about 20 million (1.64 billion over 81 delivered) | 10 million or less |
> | Check-ins that found nothing | 0 | 316 timed check-ins, most found nothing | 0 |
> | Median time from check to verdict | 8 s (4 checks, 0 without a verdict) | 6, 17, 36 min, per worker | under 5 min |
>
> A dry run says nothing about the gate: the workers were fake.
>
> Details:
>
> - Boss input 342,491: 28 uncached, 322,693 cache reads, 19,770 cache writes; 4,183 output tokens; 14 API calls in 4 boss turns; $0.0093 at list price.
> - Turns: 1 to plan the batch, 3 woken by 4 event lines, 0 by anything else. 0 event turns ended without reading, applying or answering anything; 0 status or list calls in all.
> - From the worker's done to the verdict, which includes agentNet's own check: median 9 s. The check itself took a median 0.1 s.
> - Workers: 4 runs, 4,000 input tokens. Whole batch: 39 s.
>
> Each check and its verdict:
>
> - t01 (task 1): passed its check, applied after 7 s
> - t02 (task 2): failed its check, sent back after 15 s
> - t02 (task 2): passed its check, applied after 5 s
> - t03 (task 3): passed its check, applied after 10 s

The t02 round trip is on purpose: the dry run's fake worker leaves t02's
stub in place on its first try, so the boss has a failed check to send back,
and the follow-up continues the same worker conversation.

Earlier dry runs found three problems, all fixed before this one:

- On a resumed session, Claude Code's `modelUsage` and `total_cost_usd` add
  up every run of the session so far; only `usage` and
  `model_usage_since_last_result` are per run. Summing the cumulative fields
  counted the first dry run as 789,999 tokens instead of 317,975, and the
  error grows with every turn. The boss loop now uses the per-run fields and
  records the per-call usage from the stream next to them as a check.
- The boss chained `git apply` with a command it isn't allowed (it wanted to
  try the code), the whole command was refused, and it decided Bash was off
  altogether. Its note now lists the commands it has.
- A haiku boss called task_create before loading the tool's schema and passed
  `test_command` instead of `test`. agentNet's MCP server ignored the unknown
  argument, so three tasks went in with no check; the boss noticed and queued
  them again. The boss loop now counts every task queued for the scratch repo,
  and the planning prompt names the argument. agentNet's server should refuse
  unknown arguments: its schemas already say `additionalProperties: false`.

## How it works

`tools/bench/run.sh`:

1. Builds agentNet and makes a scratch git repo in `$TMPDIR` from
   `tools/bench/repo`, with one commit.
2. Picks the state: `--state <dir>` for a real run, whose ready workers do
   the tasks. A dry run makes a new state in the temp folder with two fake
   workers (`tools/bench/dryrun/fake-command-code`, which copies in the
   reference solutions) and max-workers 2.
3. Starts the service with `agentNet up --no-boss` unless it's already
   running on that state, and stops it at the end only if it started it.
4. Runs the boss loop, `tools/bench/boss_loop.py`:
   - It starts `agentNet events` before anything else, so no line is missed.
   - Turn 1 sends the planning prompt: the batch from `tools/bench/tasks.json`,
     to queue with task_create.
   - Then it waits on the event lines. Lines about the batch's tasks, and
     worker-down lines, start a boss turn that resumes the same session
     (`--resume <session id>`) with the lines as the prompt. Lines that
     arrive while a turn runs go into the next turn together, as they would
     reach an interactive boss through its Monitor.
   - It stops when no batch task is queued, running or waiting for its check
     and no line is left, or at the timeout, the boss-turn cap or the budget.
5. Runs `tools/bench/report.py` on the results folder.

The results folder (`build/bench/<UTC time>/` by default) keeps everything
the numbers come from: `turns.jsonl` (one record per boss turn: what woke it,
start and end, usage, cost, every tool call, permission denials),
`turn-NN.ndjson` (the turn's stream with the time each line arrived),
`events.log` (every event line and whether it went to the boss), `tasks.json`
(each task's events, worker runs and merge commit), `run.json`, the diffs,
the repo's log, and `report.md`. `python3 tools/bench/report.py <folder>`
works on a folder again at any time.

Each boss turn runs:

```text
claude -p --output-format stream-json --verbose
  --mcp-config <agentNet mcp on this state>
  --append-system-prompt <a short note>
  --permission-mode dontAsk
  --allowedTools mcp__agentNet,Bash(git apply *),Bash(git add *),Bash(git commit *),
                 Bash(git status *),Bash(git diff *),Bash(git log *),Bash(git show *)
  --add-dir <state>/tasks --max-turns N [--model M] [--effort E] [--resume <session>]
```

and with the default `--boss-config isolated`, also `--strict-mcp-config
--setting-sources project`. In dontAsk mode anything outside the allowed list
is refused instead of prompted, and the boss never runs worker code: agentNet's
verifier already ran the tests in its own sandbox. agentNet's MCP server gives
the boss its instructions (until 2026-12-29 they were in the system prompt, in
the longer version of that time). The note says that event lines come as
messages (so no `agentNet wait` and no polling), where the repo is, that each diff is saved as
`<state>/tasks/<id>/changes.diff`, which git commands it has, and that nobody
is around to answer questions.

`--boss-config isolated` gives the boss only agentNet's MCP server, its
instructions and the scratch repo's empty project settings: none of your own
CLAUDE.md, hooks, plugins, skills or other MCP servers. That keeps runs
comparable between machines and keeps personal hooks out of an unattended
session. `agentNet up` starts the boss with your whole config, which costs
more on every call: on the Mac these runs were made on, a one-word reply from
haiku read 17,630 input tokens isolated and 31,863 with the owner's config.
`--boss-config user` measures the boss the way `agentNet up` runs it; no run
has used it yet.

## The tasks

Ten small, fully specified Python functions (standard library only): a URL
slug, Roman numerals, a duration parser, word wrap, run-length coding, an
ISBN-10 check, merging intervals, human-readable byte counts, a query-string
parser without urllib, and version comparison. Each is a stub in `tasks/`
with its rules in the docstring and in the task's instructions, plus its own
test file. A task's test command is `python3 -B -m unittest tests.test_tNN_name`;
`make tNN` runs the same tests, but the tasks call python3 directly because
Apple's make shim prints xcrun cache errors inside the verifier's sandbox,
and the boss would read them with every check. Every stub fails its tests,
and every reference solution in `tools/bench/dryrun/solutions` passes them in
agentNet's verifier sandbox (checked with the free run below, all ten tasks).

## Reproduce it

You need Claude Code logged in, python3, git and sqlite3. `run.sh --help`
lists every option.

A free check of the scripts, with a stand-in boss and fake workers (no model
calls, about 30 seconds):

```sh
tools/bench/run.sh --dry-run --claude tools/bench/dryrun/fake-claude --tasks 10
```

The dry run above, with a real boss on haiku and fake workers (3 tasks,
about 40 seconds, about a cent at list price; capped at 12 agentic turns and
$0.25 per boss turn, $1 in all, 10 minutes):

```sh
tools/bench/run.sh --dry-run
```

The real run, on the workers of an existing state such as the default
`~/.agentnet`:

```sh
tools/bench/run.sh --state ~/.agentnet --model opus --budget 20
```

Pass the boss model you mean to compare: the isolated boss doesn't read the
model or effort from your own settings. The ten tasks stay in that state's
task list afterwards, and the scratch repo is deleted at the end unless you
pass `--keep`. Paste the results folder's report.md under Results.

## Caveats

- Check-ins that found nothing are zero by construction, as above. The
  measurable part of the gate's intent, no polling, is in the other counts:
  event turns that did nothing, and status or list calls.
- The tasks are small and fully specified, and the baseline's 81 tasks were
  real project work. Bigger diffs and more back and forth cost more boss
  tokens, so this batch favours agentNet.
- The boss is told where each diff file is, which a boss under `agentNet up`
  isn't. task_result only shows the path for diffs over 100 kB, so without
  the hint a boss has to retype the diff for git apply.
- Every boss turn starts a new `claude -p --resume` process, which takes a
  few seconds, and `agentNet events` checks the database once a second. An
  interactive boss skips the start-up, so the benchmark's time to verdict is a
  little slower than the real thing.
- The isolated boss is leaner than `agentNet up`'s by about 14,000 input
  tokens a call on the owner's Mac (above).
- Verdicts by commit are timed to the whole second.
- On a shared state the batch waits behind any other queued tasks, and
  worker-down lines from the whole fleet reach the boss, as they would in
  normal use.
