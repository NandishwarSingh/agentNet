# How a task runs

This page follows one task from `agentNet task` (or the boss's `task_create`)
to the verdict, and covers research, answers, handoffs and the limits on each step. The
code is in src/service.simp, src/workspace.simp, src/verify.simp and
src/fleet.simp.

## States

```mermaid
stateDiagram-v2
    [*] --> queued
    queued --> running: a worker claims it
    running --> done: the worker finished
    running --> failed
    running --> needs-input: the worker asked a question
    running --> queued: worker removed, retry, service stopped
    done --> queued: answered with feedback
    failed --> queued: answered
    needs-input --> queued: answered
    queued --> cancelled
    running --> cancelled
```

Every move is a compare-and-set in SQLite, so two parts of agentNet can never
move one task at once, and each move adds a row to the events table. `done`
only means the worker finished: the check's verdict is stored next to it and
reported as its own event. `needs-input` is for a worker that can't go on
without a decision: when its run ends with a message starting with
`QUESTION:`, its changes are saved, no check runs, and the task waits there
until it's answered.

A task is `running` from the moment a worker claims it: while its workspace
is made, while the worker's program works, and while its changes are collected. The
service watches all three without waiting for any of them, so a big clone
doesn't hold up the other workers.

Cancelling a running task marks it cancelled straight away; the service
stops the worker's run within a second, records it in the runs table as
cancelled, and the worker is free for the next task.

## Claiming

The service loops about twice a second. Tasks that don't name a worker go to
Command Code workers. A Claude Code worker takes only tasks pinned to it
(`--worker`, or `worker` in `task_create`); if there are no Command Code
workers at all, it takes any task. Each idle worker in the `ready` state takes
the oldest queued task that fits, as long as fewer than `max-workers` tasks
are running (4 unless you `agentNet set max-workers N`, from 1 to 64). A task
waiting out a retry delay isn't claimed until the delay is over. Workers that
are `needs-login`, `paused` or being removed get nothing.

`agentNet pause <name>` stops a worker from getting tasks until
`agentNet resume <name>`. It finishes the task it has first. This pause is
yours and is kept apart from the state: a plan's limit that ends, a login or a
restart of the service doesn't end it. Tasks pinned to the worker wait for it.

A piece of a [project](projects.md) also waits for the project's setup, and for
the tasks it was queued to come `--after`.

## The workspace

The worker gets a fresh clone of the repo at the task's base commit, inside
its own home at `agentnet/tasks/<id>/repo`, detached at that commit and with
the `origin` remote removed. The clone runs inside the worker's sandbox, which
may read the source repo for that one command only; while the worker runs, it
can't read your repo at all.

The worker's program is started headless in that folder. Command Code:

```sh
command-code -p "<prompt>" --output-format json --max-turns 100 --skip-onboarding --yolo [--model M] [--effort E] [--resume SESSION]
```

Claude Code:

```sh
claude -p --output-format stream-json --verbose --max-turns 100 --dangerously-skip-permissions --strict-mcp-config --setting-sources project [--model M] [--effort E] [--resume SESSION] -- "<prompt>"
```

A route (`--route review`) is looked up when the task is queued and fills in
the worker, model and effort the task didn't name, so changing a route later
doesn't change tasks that are already queued.

A model is refused when its name shows it's for the other program: `opus`,
`sonnet` and `haiku` are Claude Code's, and names with a `/` are Command
Code's. A task remembers which program its model and effort were chosen for.
When it ends up on the other kind of worker, because its own is paused, gone or
the last of its kind, it runs on that worker's own model and effort, and the
service log says so.

The model and effort are the task's if it has them, otherwise the worker's,
otherwise the program's default. On a Claude Code worker `--model` takes
Claude's names: `opus`, `sonnet`, `haiku`, or a full model id. The
`fallback-models` setting is only for Command Code. The sandbox is what limits
Claude Code, as with Command Code's `--yolo`. The prompt is built in
`task_prompt` (src/workspace.simp):

```text
You are working in a git repository at <workspace>, checked out at commit <base>.
Do the task below by changing files in this repository only.
Don't commit, push, or change git settings: your changes are collected as a diff when you finish.
Your work will be checked by running this command at the repository's root: <test>
When you're done, reply with a short summary of what you changed and anything you couldn't do.

Task:
<instructions>
```

The event stream of the run is appended to
`~/.agentnet/tasks/<id>/events.ndjson`, and one row per run goes in the `runs`
table (worker, model, outcome, turns, tool calls, tokens, time).

While a command runs, Command Code sends its output in `tool_update` lines,
each with what was printed since the one before it. The event for the
command's end has at most 30,000 characters per stream, so the middle of longer
output is only in the updates. One program that printed without stopping filled
2.5 GB with them, so the log takes the first 256 KB of a command's updates and
the newest 128 KB after that wait in memory. They're dropped when the command
ends. If it never does, they're logged before the `result` line, or at the end
of the run when there's none, and what came between is missing without a mark.
Up to 64 commands running at once are counted each on their own, and any more
share one count, so with updates of 96 KB a run keeps at most about 15 MB in memory.

`message_update` lines aren't logged: each repeats the whole message so far,
and `message_end` has all of it.

## Collecting the changes

When the run ends, agentNet runs `git add -A` and
`git diff --cached --binary <base>` in the workspace, inside the worker's
sandbox, and saves the result as `~/.agentnet/tasks/<id>/changes.diff`. New
files are included; Command Code's own `.commandcode/` folder isn't. The diff
is collected even when the run failed, so partial work isn't lost. The worker's
final message becomes the task's result.

## The check

If the task has a test command and the run finished, the verifier takes over,
in its own sandbox with a new home for each check (under `~/.agentnet/verify`,
deleted afterwards), no logins and 20 test ports of its own (from 48980 up). Up to 8 checks run at
once; more wait their turn:

1. It clones the repo at the base commit and applies `changes.diff` with
   `git apply --index`. A diff that doesn't apply fails the check.
2. It runs the test command at the clone's root with `sh -c`. Exit 0 passes,
   and a test that runs out of time fails.
3. When the test exits with anything else, it runs once more without the
   changes: the same command, limits and test ports, in a second clone at the
   base commit in the same home.

The second run decides what a failing test means:

| Without the changes | Verdict |
|---|---|
| It passes | `failed: <command> exited <code>` |
| It fails too | the same, and a second line says it also fails without the changes |
| It fails too, and both outputs have "operation not permitted" in them | `couldn't check: <command> needs something the check's sandbox refuses, and fails the same way without the changes` |
| It can't be set up, or runs out of time | `failed: <command> exited <code>` |

Each verdict ends with the last 20 lines of the task's own run. "Couldn't
check" is neither passed nor failed: the sandbox refused something the test
needs, such as a random localhost port, so the check can't tell whether the
changes work. `agentNet status` and `agentNet stats` show it as `unsure`. A
line about xcrun's cache (`xcrun_db`) doesn't count: Apple's make and cc print
it on every run in the sandbox and work without that cache.

Setting up has 10 minutes and the test 20, and so do the second clone and the
second run. The full output goes to `~/.agentnet/tasks/<id>/verify.log`: the
task's own, then, if there was a second run, a line
`--- the same test without the changes ---` and that run's.
`agentNet verify <id>` runs the check again by hand.

A run of the test ends when the test command does, and anything it left
running is killed.

The test runs with HOME set to the check's own folder and the same limits as a
worker, so it can't use anything under your home: no pip, npm or cargo caches
and no tools installed there. Tools in /opt/homebrew, /usr/local and the
system folders work, and so does fetching dependencies from the internet.
Apple's xcrun writes a cache to the per-user temp folder, which the sandbox
blocks, so a test that compiles through Xcode may fail in the check.

A task without a test command is reported as done but not checked.

## Research tasks

`agentNet task "<question>" --research` (or `research: true` in `task_create`)
queues a question to answer from the web. It's a task like any other, in a
clone of an empty repo that agentNet keeps at `~/.agentnet/research`, so
retries, handoffs, questions and answers work the same. The worker writes
`facts.json`:

```json
{"facts": [{"claim": "The course costs $449",
            "url": "https://example.com/course",
            "quote": "Enroll today for $449"}],
 "not_found": ["how many people take the exam each year"]}
```

Its check is `agentNet check-facts facts.json`, run in the check's sandbox. It
opens each url once with curl (8 at a time, 25 seconds and 8 MB each) and looks
for the quote in the page's text, then in its source, since some pages keep
their text in a script. Only letters and digits are compared, so quote marks,
spaces and currency signs don't matter, but a number has to be the whole number:
"$449" isn't found in "$4,490". `...` in a quote stands for up to 400 skipped
letters, or for more when the piece after it is long, and then the result says the
parts are far from each other. PDFs are read when `pdftotext` is installed. Each fact gets one of these:

| Mark | Meaning |
|---|---|
| `on the page` | The quote is there. If a number in the claim isn't in the quote, it says which |
| `NOT on the page` | The page opened and the quote isn't there: the task fails. It may still be real: a site can show other prices by country, or fill them in with a script, which curl doesn't run |
| `couldn't open` | No answer, an error page or an empty one. The task fails only for other reasons, and when no page opened at all it's "couldn't check" |

A fact without a claim, a full url and a quote of at least 12 letters or digits
in one piece is a fault, and so is an answer without a `not_found` list or with nothing in
it. A fault fails the task. There's no second run without the changes.

"On the page" means the page says it. Whether the page is right, and whether the
claim follows from the quote, is for whoever asked to judge. `task_result` shows
every fact with its mark, its quote and its url.

## Failures

Some failures are handled without the boss:

- A lost connection or a crash is retried on the count for its own kind, so
  three lost connections don't use up a task's crash retries. An answer from
  the boss starts the counts over.
- A usage limit pauses the worker until the reset time the program reports,
  and another one continues the task. While the pause has more than an hour to
  go, queued tasks meant for that worker go to any worker that's ready.
- If a Claude Code worker is logged out or its login ran out, it goes back to
  `needs-login`, the boss gets a worker-down event saying to run
  `agentNet login <name>`, and the task goes back to the queue. A task this
  happens to twice fails.
- A model that isn't in the worker's plan: the task goes on with the next
  model in the `fallback-models` setting, then the worker's own, and fails
  when each has been refused. That setting is only for Command Code.
  `agentNet logs` and the service log say which.
- A run that goes 5 minutes without using a tool is only thinking, which one
  endless turn can do for the whole run. The boss gets a stalled line, and at 8
  minutes the run is stopped and started again in the same workspace, told to
  write something first. That's done once per attempt. A tool that's still
  running, a long test say, isn't a stall.
- A run that hits its 30 minutes is continued once by another run, from its
  changes. The second time, the task fails.
- When the workspace can't be made or the worker's program can't start, the worker is
  taken to be broken: it's paused for 30 minutes, the boss gets a worker-down
  line, and the task goes to another worker. If the task can't be started a
  second time either, it fails. A task whose repo or base commit is gone
  fails at once and pauses nobody.

## Events

A session waits for its own tasks with `agentNet wait <task>...`. It ends as soon
as one of them has a verdict, failed, asks something or was cancelled, prints
that line and names the ones still going. With `--all` it ends when all are over,
or one asks something. It also ends, with exit code 1, when the service isn't
running or no worker could take a queued task for 10 seconds, and says why.

`agentNet events` prints a line for each of these and nothing else, for every
task:

```text
2026-12-21T21:50:25.242Z task 1 passed its check
2026-12-21T21:51:06.898Z task 2 failed its check: grep -q good README.md exited 1
<time> task 3 is done but wasn't checked: the task has no test command
<time> task 3 couldn't be checked: make test needs something the check's sandbox refuses, and fails the same way without the changes
<time> task 4 (w1) failed: <reason>
<time> task 5 (w1) needs an answer: <first line of the question>
<time> task 6 (w1) is stalled: 5 min of thinking without using a tool; it's started again if that goes on
<time> worker w1 is down: paused until <time>: <the limit message>
<time> worker w1 is free: nothing is queued for it
```

A worker is free when it's ready, its last task is over and collected, and
there's no queued task it could take, not even one waiting out a retry delay.
The line comes once, when the worker gets there from a task, a pause or a lost
login, and again after its next task. A worker that's free when the service
starts, or that was just added, gets no line, and neither does one held back by
`max-workers`.

Queued, running, done, requeued and cancelled stay quiet. With no options it
prints only what happens from now on; `--since <event id>` starts after that
event, and `--once` prints what's there and exits. Lines are one line each, at
most 300 characters, with control characters replaced by spaces.

## Answers

`agentNet answer <id> "<text>"` (or the boss's `task_answer`) puts a done,
failed or needs-input task back in the queue with the text attached:

- If the worker that ran it is still there, the task is pinned to it, and it
  resumes the same session (`--resume`) in the workspace it
  left. Its prompt is "The boss read what you did on this task and replied:"
  followed by your text.
- Otherwise any worker takes it: a fresh clone, with the earlier changes
  applied, the original instructions, and "The boss looked at the last attempt
  and answered:" followed by your text.

The old verdict is cleared and the check runs again on the new diff.

A running task hears the text too, without stopping: it comes with the result
of the worker's next step, or instead of its next write if that's sooner. A
queued task can't be answered.

The prompt tells workers to decide small things themselves and say what they
chose. When a worker can't go on without a decision, it ends its run with a
message starting with `QUESTION:`. Its changes so far are saved, the task goes
to `needs-input` instead of `done`, and no check runs. `agentNet events` prints
`<time> task 5 (w1) needs an answer: <first line of the question>`, and the
boss reads it with `task_result` (or `agentNet logs <id>`). Answering sends
the task back as above; when another worker takes it, its prompt has both the
question and the answer.

## Handoffs

When a run is taken off a worker before it finishes (the worker was removed,
the service stopped, the connection dropped, a usage limit, a crash), agentNet
keeps what it changed so far as `partial.diff` and writes `handoff.txt` with
the reason and the worker's last message, fenced as that worker's words. The
task goes back in the queue, and the next worker starts from a fresh clone
with `partial.diff` applied and the handoff note in its prompt.

## Limits

| What | Limit |
|---|---|
| Runs at once | `max-workers`, 4 by default |
| Turns per run | 100 |
| One worker run | 30 minutes, continued once; in a project, 20 minutes without a changed file and 4 hours in all |
| Thinking without using a tool | 5 minutes to the boss's warning, 8 to a restart |
| Making the workspace | 10 minutes |
| Setting up the check | 10 minutes, and again for a second run |
| The test command | 20 minutes, and again for a second run |
| Connection retries | 5 tries in a row that got nothing done, waiting 30 s, 1, 2 and 4 min; 20 in all |
| Crash retries | 3 tries, waiting 5 s and 10 s |
| Tries at starting a task | 2, the first one pausing the worker for 30 minutes |
| Usage limit pause | the reset time in the message, or 30 minutes |
| Collecting the changes | 2 minutes |
| A task's changes, as a diff | 10 MB; over that the task fails, since it's nearly always packages or build output missing from `.gitignore` |
| Diff shown by `task_result` | 100,000 bytes (the file has all of it) |

## Files

```text
~/.agentnet/            or $AGENTNET_HOME
  agentnet.db           workers, tasks, events, runs and settings (SQLite)
  service.log           one line for each thing the service did
  boxes/<name>/         homes of the workers agentNet made
  tasks/<id>/           changes.diff, verify.log, events.ndjson; partial.diff and handoff.txt after a handoff
  research/             the empty repo research tasks start from
  verify/               a home for each check while it runs
  projects/<id>/        a project's branch (team.git) and its set-up copies (warm/)
  programs/             the copy of node Command Code runs on
  boss/mcp.json         the MCP config the boss starts with
  runs/                 event streams from agentNet run
```

A task's workspace is in its worker's home, at `agentnet/tasks/<id>/repo`.
