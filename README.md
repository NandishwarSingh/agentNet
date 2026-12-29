# agentNet

agentNet gives your Claude Code sessions a small team of agents on one Mac.
You talk to Claude Code as usual. It does the hard parts itself and hands
pieces to workers, each in its own macOS sandbox, which run Command Code or
Claude Code, then reviews and merges what they send back. After
`agentNet connect`, any session can do that, in any folder.

A session that hands out work is called the boss here, though it's more of a
coworker who runs as you, outside the sandboxes, and speaks for the rest. It
reaches agentNet through MCP tools, and the workers' programs run headless, so
nothing types into terminals or reads screens. Each worker has its own copy of
the code, what it finishes comes back as a diff, and agentNet runs the task's
test command on that diff in a separate sandbox before the boss looks at it. A
task can also be a question to answer from the web: then agentNet opens each
page the worker names and looks for the words it quoted. Code that a session
hands out is always written on a shared branch, where each worker is shown the
others' changes while it works ([projects](#build-something-together)). Three
workers finished a library that way in 16 minutes with all 1,229 tests
passing; on separate copies their pieces didn't fit together
([BENCHMARKS.md](BENCHMARKS.md), one run each). The boss hears about a task
only when its check has a verdict, it failed outright or its worker has a
question, so it never checks in on a timer. agentNet is written in
[Simple](https://github.com/NandishwarSingh/simple-lang), a small compiled
language; the build fetches its compiler at a pinned commit.

```mermaid
flowchart LR
    boss["Your Claude Code session"] -->|MCP tools| db[("agentNet state in SQLite")]
    db --> svc["agentNet service"]
    svc --> w1["Worker w1 in its sandbox"]
    svc --> w2["Worker w2 in its sandbox"]
    svc -->|diff and test command| ver["Verifier in its own sandbox"]
    svc -->|results and verdicts| db
    db -->|agentNet wait| boss
```

## Requirements

- macOS. Workers run in `sandbox-exec` sandboxes, so there's no Linux version.
  Tested on macOS 26 on Apple silicon.
- The Xcode command line tools (`xcode-select --install`) for git, make and
  the C and C++ compilers. sqlite3 comes with macOS. The first build fetches
  simple-lang from GitHub, so it needs the network.
- [Command Code](https://commandcode.ai/docs) for Command Code workers, and an
  account for each to log in with. It's the `command-code` npm package and
  needs Node 22.15 or newer, installed under /opt/homebrew or /usr/local. A
  worker's sandbox can't see anything in your home folder, so a Node from nvm
  (in ~/.nvm) won't work for workers.
- [Claude Code](https://code.claude.com/docs/en/overview) (`claude`) for the
  boss and for Claude Code workers. A Claude Code worker runs the same copy
  installed on your Mac, so it updates when yours does. Without it, `agentNet
  up --no-boss` runs everything else and you queue tasks yourself.

## Install

```sh
git clone https://github.com/NandishwarSingh/agentNet.git
cd agentNet
./install.sh
```

install.sh checks for the tools above and lists what's missing, builds the
Simple compiler at the commit in `toolchain/simple.ref` (into `.toolchain/`),
builds agentNet and installs it as `~/.local/bin/agentNet`. It warns, without
stopping, when command-code or claude is missing or where workers can't see
it, and when `~/.local/bin` isn't on your PATH. The first run took 11 seconds
on an Apple silicon Mac; running it again, after a `git pull` say, takes under
a second. `PREFIX=/usr/local ./install.sh` installs into /usr/local/bin.

State lives in `~/.agentnet` (or `$AGENTNET_HOME`). To uninstall, run
`agentNet down` and delete `~/.local/bin/agentNet` and `~/.agentnet`, which
also deletes the workers agentNet made, logins included.

## Add a worker

A worker is a folder that its program uses as its home, with that program's
login in it. It runs Command Code unless you pass `--kind claude`. If you
already have a Command Code folder, adopt it:

```sh
agentNet add w1 --adopt ~/Sandboxes/cc1
```

agentNet runs `command-code status` inside the sandbox and refuses a folder
that isn't logged in. It also refuses while any Command Code that it didn't
start is running on the Mac: it can't tell which sandbox such a process uses,
and two programs must never drive one worker. The login stays in the folder.

Or make a new one:

```sh
agentNet add w1
```

This makes `~/.agentnet/boxes/w1` and runs `command-code login` inside the new
sandbox, in your terminal. With `--no-login` you can do that later with
`agentNet login w1`.

The worker shows `needs-login` until then. While it's running, the service
checks each such worker every 15 seconds and marks it `ready` once the program
is logged in, so it starts taking tasks without another step.

To add a Claude Code worker instead:

```sh
agentNet add c1 --kind claude --model opus
```

Without `--kind`, or with `--kind command-code`, it's a Command Code worker.
`--adopt` works only for Command Code. `--model` takes Claude's names on a
Claude worker: `opus`, `sonnet`, `haiku`, or a full model id. The
`fallback-models` setting is only for Command Code. The MCP tool `worker_add`
takes `kind` too.

A Claude worker can use a different account from yours. It's a real login of
that account, and its runs count against that account's plan limits.

`agentNet add` runs the program's login in the worker's sandbox on your
terminal. For Claude Code the browser can't hand the login back by itself:
open the printed link, sign in with the account the worker should use, and
paste the code it shows into the terminal. Then it prints the account it's
signed in as. `agentNet login <name>` runs it again later, for either kind.

Tasks that don't name a worker go to Command Code workers. A Claude worker
takes the tasks that name it (`--worker <name>`, or `worker` in `task_create`),
so its plan is kept for work you pick. If there are no Command Code workers at
all, it takes any task.

`agentNet ls` shows each worker with its state, test ports, model and sandbox.
A worker can have its own model and reasoning effort (`--model`, `--effort` on
`add`), and a task can override both. To check that a worker really works,
`agentNet run w1 "Reply with the word ready"` runs one prompt in its sandbox
and prints the outcome, turns and tokens. Each worker gets 20 test ports on
localhost (47800 up, in `TEST_PORT_LO` and `TEST_PORT_HI`) that only it can
reach. At most 4 workers run at once; `agentNet set max-workers 2` changes that.

Command Code plans don't include every model. When a Command Code worker's plan
doesn't have the model it was asked to use, the task goes on with the next one
in `fallback-models`, and then with the worker's own:

```sh
agentNet set fallback-models "qwen/qwen4-max, deepseek/deepseek-v4.1-flash"
```

Different work suits different models. A route gives a kind of task a name, and
the name picks the model, the effort and, after an `@`, the worker. Any of them
can be left out, and you choose the names:

```sh
agentNet set route.small "deepseek/deepseek-v4.1-flash low"
agentNet set route.review "minimax/minimax-m4 high"
agentNet set route.hard "@c1"
agentNet task "Review src/queue.c for races" --repo . --route review
```

A route without a worker goes to any free Command Code worker, so two reviews
can run at once instead of waiting for the one worker that has the right model.
`--worker`, `--model` and `--effort` on the task win over the route.
`agentNet get routes` lists them, and setting one to `""` removes it. Limits
belong to an account, not a model: a worker that has used up its plan stays
paused whatever the route says.

## Connect Claude Code

```sh
agentNet connect
```

This adds agentNet's MCP server to your Claude Code user settings (with
`claude mcp add`), so every new session has its tools and knows how to use
them. Nothing else about the session changes, and it uses the team only when
you ask for it or the work splits into pieces that can go on at the same time.
Several sessions can share the workers: each waits for its own tasks.

The service, which runs the queue, starts by itself when a session queues a
task. `agentNet down` stops it and every run; running tasks go back in the
queue with their partial work and carry on the next time it starts. It logs what
it does to `~/.agentnet/service.log`. `agentNet disconnect` takes the tools
out of Claude Code again.

If you'd rather keep the tools out of your other sessions, skip `connect` and
start one that has them, in the folder you want to work in:

```sh
agentNet up             # start the service, then Claude Code here with the tools
agentNet up --no-boss   # only the service; queue tasks by hand
```

Running `up` again is safe: it says what's already running and starts only what
isn't.

## Your first task

### From a session

Tell Claude Code what you want and how to check it, in plain words:

```text
Have a worker make ./build.sh --clean delete the build folder before building. Check it with sh tests/run.sh.
```

It queues the piece with `task_create`, runs `agentNet wait 1` in the
background and goes on with its own part. When the wait ends with "task 1
passed its check", Claude Code picks that up by itself. It reads the diff, the
test output and the worker's summary, applies the diff with
`git apply` and commits it the way the repo does. When a check fails, it sends
the task back with specific feedback through `task_answer`. When a worker asks
something that's yours to decide, it asks you. These steps are in
[boss/instructions.md](boss/instructions.md), which the MCP server hands to
each session.

The tools are `worker_list`, `worker_add`, `worker_remove`, `task_create`,
`task_list`, `task_status`, `task_result`, `task_cancel` and `task_answer`, and
for projects `project_new`, `project_status`, `project_decide`, `project_diff`
and `landing_decide`.
They go through your usual Claude Code permission settings. A session started
with `agentNet up` has them approved already, and nothing else.

### Ask a question

```text
Ask a worker which online courses for the AWS welding inspector exam cost under $500.
```

That's a research task: `research: true` in `task_create`, or by hand:

```sh
agentNet task "Which online courses for the AWS welding inspector exam cost under $500?" --research
```

The worker answers with facts, each a claim, a url and the words on that page
that say it, and a list of what it couldn't find. The check then opens every
page and looks for the quote, comparing only letters and whole numbers. A quote that
isn't there fails the task, and a number in a claim that isn't in its quote is
pointed out. It can't tell whether a page is right or a claim follows from its
quote, so the session still has to judge that. Pages that only open with a login,
or refuse anything but a browser, are listed as not opened.

### Build something together

```text
Have the team build the currency support: conversion, the cart and the receipt page. Check with pnpm test.
```

Claude Code starts a project, settles what the pieces have to agree on, and
queues them. Each worker has its own copy of one shared branch. Finished parts
are merged and tested one at a time, then they reach everybody's copy at once.
A worker that read `helper.py` before somebody changed it is stopped at its next
write and shown the change:

```text
The team's code changed under you, and your copy now has it merged in:
- w2, piece 12 (Currencies): format_price takes the currency now, so shops can sell in more than one
It touches files you've read or changed: helper.py
```

Your repository isn't touched until the session applies the result.
[docs/projects.md](docs/projects.md) has the rest: how to start one by hand,
what a worker is told and when, and when one worker is the better choice.

### By hand

The same steps work from any terminal while the service runs (`agentNet up --no-boss`).

1. Queue the task. `--repo` is a git repository on this Mac, and `--test` is
   a command run at its root. The worker starts from HEAD unless you give
   `--base`; `--worker`, `--model` and `--effort` are optional.

   ```sh
   agentNet task "Make ./build.sh --clean delete the build folder before building" --repo . --test "sh tests/run.sh"
   ```

   It prints `queued task 1 for any worker:` with the repo and the commit.

2. Wait for the verdict. From the moment it starts, `agentNet events` prints
   one line for each thing that needs you and nothing in between (Ctrl-C to
   stop):

   ```console
   $ agentNet events
   2026-12-21T21:50:25.242Z task 1 passed its check
   ```

   A failed check reads `task 1 failed its check: sh tests/run.sh exited 1`.
   `agentNet wait 1` prints the same line and exits, for a script say.
   `agentNet events --since 0 --once` prints every line so far and exits.

3. `agentNet tasks` lists every task with its state and worker, and
   `--state done` shows one state. `done` there means the worker finished;
   the event above is the check's verdict.

4. Review it. Task 1's files are in `~/.agentnet/tasks/1/`: `changes.diff`,
   `verify.log` with the test's output, and `events.ndjson` with the worker's
   whole session. `agentNet logs 1` prints that session as
   messages and tool calls, while the task runs and after it finishes. Its
   summary and verdict are in the database:

   ```sh
   less ~/.agentnet/tasks/1/changes.diff
   sqlite3 ~/.agentnet/agentnet.db "SELECT verify, result FROM tasks WHERE id = 1"
   ```

5. Take it or send it back. Nothing gets committed for you, so apply the diff
   and commit it yourself:

   ```sh
   git apply ~/.agentnet/tasks/1/changes.diff
   ```

   `agentNet answer` also reaches a task that's still running, at its next step.

   Or answer with feedback. If the worker that did it is still there, it
   continues the same conversation in the workspace it left;
   otherwise another worker starts from the changes so far.

   ```sh
   agentNet answer 1 "Also print which folder was deleted, and add a test for --clean"
   ```

   It says the task is back in the queue for w1, continuing its
   conversation, and you're back at step 2. `agentNet cancel 1` drops a
   task, and `agentNet verify 1` runs the check again.

   A worker that can't go on without a decision ends its run with a message
   starting with `QUESTION:`. Its changes so far are saved, no check runs, and
   the task waits in `needs-input`. `agentNet events` prints `task 5 (w1)
   needs an answer: <first line of the question>`, and answering it sends the
   task back the same way; if another worker takes it, it is told both the
   question and the answer.

[docs/tasks.md](docs/tasks.md) covers the rest of a task's life: the states,
what the worker is told, the workspace, the check and the time limits.

## When things fail

agentNet sorts these out by itself, keeping the task's partial work each
time. It tells them apart by the run's error text and stderr only, never the
worker's own words, so a task about rate limits can't pause its worker.

- A dropped connection is retried after 30 seconds, then 1, 2 and 4 minutes.
  The same conversation goes on, so the worker keeps what it had read and
  worked out. The fifth drop in a row that got nothing done fails the task.
- A usage or rate limit pauses that worker until the reset time the program
  reports (30 minutes if there's none), gives the task to another worker and
  sends one `worker w1 is down` line. The worker comes back by itself. If the
  pause is over an hour, tasks meant for that worker go to any other. After
  upgrading a plan, `agentNet rm` and `agentNet add --adopt` the worker to use
  it before the reset time. If a Claude worker is logged out or its login ran
  out, it goes back to `needs-login`, the boss gets a line saying to run
  `agentNet login <name>`, and the task goes back to the queue.
- A Command Code model that isn't in the worker's plan is swapped for the next
  one in `fallback-models`. The task fails when none is left.
- A crash (the run was killed or ended without a result) runs again after 5
  and then 10 seconds. The third one fails the task.
- A worker that can't start a task (its clone fails, or its program won't
  start) is paused for 30 minutes and the task goes to another worker, so one
  broken worker doesn't fail the whole queue.
- A worker that only thinks for 5 minutes sends the boss an `is stalled` line,
  and at 8 its run is started again, once, with what it has written so far.
- A run that hits the 30-minute limit is continued once from its changes. In a
  project there's no such limit while files keep changing.
- An effort the model doesn't take is changed to the nearest one it does.
- Anything else fails the task with its reason, like the 100-turn cap.
- `agentNet pause w1` gives a worker no new tasks. It finishes the one it has,
  and tasks pinned to it wait until `agentNet resume w1`.
- `agentNet rm w1` on a busy worker stops its run and requeues the task with
  its changes and last message, for the next worker to finish. The sandbox
  stays unless you add `--purge`.
- If the service dies, the next `agentNet up` requeues what was running.

## Security model

A worker reads the system folders and its own home and writes only to its
home, so it can't see your home, other workers or agentNet's state. It reaches
the internet but nothing on this Mac beyond its own test ports, and starts
with an empty environment, so no tokens or keys from your shell. Command Code
runs with `--yolo` and Claude Code with `--dangerously-skip-permissions` in
there: the sandbox is the limit, not prompts.

A worker's login is readable by its agent program only, not by the code that
runs in its sandbox.

The check doesn't trust the worker: the diff goes onto a fresh clone and the
test runs in a separate verifier sandbox with no logins. Whatever a worker or
its code wrote reaches the boss fenced and labelled as data, and the boss is
told never to follow instructions in it. agentNet opens no network port.

Not covered: the boss is Claude Code running as you, outside any sandbox, and
a diff you apply is code you'll run, so read it. A worker could also send its
workspace (your repo at the base commit) anywhere on the internet. More, with
the tests behind each claim, in [docs/security.md](docs/security.md).

## Commands

```text
connect               give your Claude Code sessions agentNet's tools; disconnect undoes it
up [--no-boss]        start the service, then the boss (Claude Code) here
down                  stop the service, the boss and every worker
add <name> [--kind command-code|claude] [--adopt <sandbox>] [--model <m>] [--effort <e>] [--no-login]
                      add a worker (and log it in), or adopt a sandbox
login <name>          log a worker in, for the first time or again
rm <name> [--purge]   remove a worker (its sandbox stays unless --purge)
pause <name>          give a worker no new tasks; it finishes the one it has
resume <name>         give a paused worker tasks again
ls                    workers, their state, test ports, model and sandbox
run <name> "<prompt>" [--max-turns N] [--timeout S]
                      run one prompt on a worker now and show the result
exec <name> [--] <command> [args...]
                      run a command in a worker's sandbox
task "<instructions>" --repo <path> [--base <rev>] [--test "<cmd>"] [--route <name>] [--worker <name>] [--model <m>] [--effort <e>]
                      queue a task
task "<question>" --research [--worker <name>] ...
                      queue a question to answer from the web; every quote is checked against its page
project new <name> --repo <path> [--test "<cmd>"] [--setup "<cmd>"] "<goal>"
                      start a project that several workers build together
project [<name> [diff|decide|learned|set|close] ...]
                      the projects, one of them, what it made, or settle something for its workers
task "<instructions>" --project <name> [--title "<title>"] [--after <task>,<task>] ...
                      queue a piece of a project
landing <id> let-in|turn-down "<why>"
                      decide about a part that's held for you
wait <task>... [--all]  return when one needs you, or with --all when every one is over
tasks [--state <state>]  the tasks and where each stands
cancel <task>         cancel a task
answer <task> "<text>"  answer a task, tell a running one something, or send it back with feedback
verify <task>         check a done task's work again
status [--watch]      workers, tasks and the queue; --watch redraws it every second
logs <task>           a task's output so far
stats [--hours N]     tokens, turns, time and retries per task and worker
                      in the last N hours (default 24)
events [--since <id>] [--once]
                      follow the events that need the boss, one line each
set <name> <value>    change a setting (max-workers, fallback-models, route.<name>)
get <name>            show a setting; get routes shows every route
mcp                   the boss's tools over MCP (stdin and stdout)
help                  this text
version               print the version
```

That's `agentNet help` without its first line. Other exit codes: 0 when it
worked, 1 when the command failed, 2 for bad usage. Where agentNet keeps each
file is in [docs/tasks.md](docs/tasks.md#files).

## Status

Everything in [PLAN.md](PLAN.md) is built, and it's used to build itself. In a
[benchmark](BENCHMARKS.md) of ten small tasks on three real workers, all ten
were merged in 84 seconds and the boss read 68,162 tokens per task. It has
only been run on one Mac so far, with up to three workers at once.

## Building and testing

```sh
make build/agentNet    # build into build/
make test              # CLI, unit, scenario and privacy tests
sh tools/ci-local.sh   # the same in a clean clone of HEAD
```

Scenario tests need macOS and use a fake Command Code, so no logins; some use
the workers' test ports, so run one at a time. GitHub CI runs Linux.

Licence: GPL-3.0, see [LICENSE](LICENSE).
