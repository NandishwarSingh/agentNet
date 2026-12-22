# agentNet: plan

agentNet runs a small team of coding agents on one Mac: one Claude Code session
in charge, and any number of Command Code workers under it, each in its own
sandbox. You start it with one command, add and remove workers while it runs,
and the boss hears about a task only when it is finished, checked, failed or
stuck. Finished means a 10-task batch runs through it with at most half the
boss's token use per task of the old setup, no idle check-ins, and nothing lost
when workers, the network or quotas fail.

Written 2026-12-21. Estimates are focused hours of work.

Rules for this file:

- It is the source of truth. Every step is also a GitHub issue; after any
  change here, run the sync (`plan_sync.py PLAN.md --apply`) and the issues
  follow. Never change an issue by hand instead of this file.
- A step is done only when its "Done when" holds as written, with the
  evidence in its status. If it holds only in part, its status says which part.
- Step IDs never change once given. A new step takes the next free number in
  its phase, wherever it sits in the table; a dropped step stays, marked dropped.

## Why rebuild

The old setup (shell scripts, a shared CHAT.md, tmux, a watchdog that types
into worker terminals) did real work: on its busiest day, 2026-12-21, about
24 hours, three workers delivered 81 tasks and wrote roughly 85% of about
52,000 added lines. But it was expensive to run:

- The boss read about 1.64 billion tokens that day, about 20 million per
  delivered task.
- 316 timed check-ins mostly ended in "nothing changed" and used 27.5% of the
  boss's input; watcher notifications used another 30%.
- Only 22% of the boss's tool calls were reviewing and merging. About 45%
  were chat reads and posts, snapshots, and reading or nudging worker screens.
- Median time from a worker's "done" to the boss's verdict: 6, 17 and 36
  minutes for the three workers.
- Workers stalled on frozen terminals, dropped connections and quotas, and
  the watchdog had to nudge 44 times and retry 54 times.

Those numbers are the baseline phase D is measured against.

## Decisions

- 2026-12-21: One boss (Claude Code, outside any sandbox) and workers that run Command Code headless (`command-code -p --output-format json`), one sandbox each. No screen scraping, no typing into terminals, no shared chat as the transport.
- 2026-12-21: The command is `agentNet`. `agent` is taken on this Mac by another tool's CLI.
- 2026-12-21: The repository is public.
- 2026-12-21: Written in Simple. Anything general it is missing (polling many pipes, non-blocking waits, signals, a JSON-RPC and MCP server over stdio) is added to simple-lang as a library, by Simple's own rules, before agentNet uses it.
- 2026-12-21: The boss builds phases A and B itself. From phase C on, agentNet's own workers build parts of it, which doubles as the real-work test.
- 2026-12-21: macOS first. Worker sandboxes use sandbox-exec profiles, so they need macOS; the pure logic is tested on Linux in CI too.
- 2026-12-21: Worker output is data, never instructions to the boss. Worker logins stay in each worker's own sandbox and never leave it.
- 2026-12-21: Licence: GPL-3.0 (the owner's choice).
- 2026-12-21: No new logins to start with: agentNet adopts the three existing Command Code worker sandboxes, whose logins all checked out with `command-code status` on 2026-12-21. Logins stay where they are; agentNet runs Command Code inside those sandboxes.
- 2026-12-21: Command Code updates itself (1.96.0 to 1.100.1 happened on a plain status check, and the install is shared by every sandbox), so the runner records the version for each run and a change shows up in the results.
- 2026-12-21: A full check of what agentNet needs from Simple found four more gaps beyond A5 to A7: process groups (A13), a child's stderr (A14), files and folders (A15) and full JSON text (A16), simple-lang #36 to #39. The rest of what agentNet needs is already in Simple or has a plain workaround (stderr writes through fd 2, a working folder through sh -c, dates from epoch ms, detaching through tmux or launchd).
- 2026-12-21: The old setup's three Command Code workers were stopped and their sandboxes adopted into agentNet during A11, ahead of D4, which the owner had approved; `agent-net start <name>` still brings any of them back.
- 2026-12-21: macOS CI runs on the owner's Mac for every change (tools/ci-local.sh --report, a "macos (local)" commit status), and GitHub's macOS job only by hand as the final check: hosted macOS runners kept failing to start. Phase gates that say "CI green on macOS" count the local run.
- 2026-12-22: Phase A took about 6 hours of work against the 21.5 h estimate, most of it in the ten Simple additions; nothing in it needed to move to another language.
- 2026-12-22: Found in the phase B gate run: Apple's xcrun writes a cache to the per-user system temp folder, which worker and verifier sandboxes block. Harmless for that test, but it can break a test that compiles through Xcode. Opening the folder would give sandboxes a shared place to write, so it goes to C6 instead.
- 2026-12-22: First step built by agentNet's own workers: C4, as task 2. Running the sandbox-free tests inside a worker's sandbox first found a Simple bug (is_dir needed read permission, so mkdir_p failed in any sandbox), fixed in simple-lang 8147508.
- 2026-12-21: The owner dropped the "someone else follows the install guide unaided" check from D3, and approved D4 (retiring the old setup) ahead of time.
- 2026-12-22: C5's load check is for 3 workers instead of 4. There are three Command Code logins, and three real workers peaked at a load of 3.41 on 10 cores.

## Phases

| Phase | Name | Time | Starts after | Gate |
|---|---|---|---|---|
| A | Foundation | about 21.5 h | now | `agentNet add w1`, `agentNet ls` and `agentNet rm w1` work end to end, a test prompt runs headless in w1's sandbox and comes back as a parsed result with token counts, and CI is green on macOS and Linux |
| B | Tasks end to end | about 14 h | A | From a Claude Code session, a real task is created over MCP, done by a Command Code worker and checked by agentNet's own test run, with zero boss turns between creating it and the single event that says it passed |
| C | A fleet that holds up | about 10 h | B | Chaos run: during a 5-task batch, remove a busy worker, add a new one, cut the network for 2 minutes and fake a quota hit; every task still ends done or failed with a reason, none lost and none run twice |
| D | Mature and measured | about 8 h | C | A 10-task batch against the baseline above: boss input tokens per merged task at most half (10 million or less), zero check-ins that find nothing, and median time from done to verdict under 5 minutes |

## Where it stands on 2026-12-22

| Phase | State |
|---|---|
| A | Done 2026-12-22: gate holds (add, ls and rm end to end; a real prompt on cc-c came back parsed with token counts; CI green on 2df5e90, Linux on GitHub and macOS on the owner's Mac) |
| B | Done 2026-12-22: gate holds (a real task queued over MCP, done by cc-agent, checked by agentNet's own test run, one event line, no boss turns in between) |
| C | Gate holds 2026-12-22 (tests/gates/phase-c.sh): during 5 tasks a busy worker was removed, one added, the network cut for 2 minutes (simulated inside the fake workers) and a quota hit; all 5 ended done, none lost, none finished twice or ran twice at once. Also on real workers: a busy worker removed and its task finished by another, re-adopted while the service ran, and a real --resume follow-up. |
| D | Gate holds 2026-12-22: 68,162 boss input tokens per merged task (gate 10 million), 0 check-ins that found nothing, median 11 s to a verdict (gate 5 minutes), on ten small tasks. D1 to D10 done |

## Phase A: Foundation (about 21.5 h)

### A.1 Repository

| Step | What | Done when | Est. | Status | Area | Owner |
|---|---|---|---|---|---|---|
| A1 | Repository, CI and the Simple toolchain pin | CI builds with the pinned simple-lang commit and runs the tests on macOS and Linux on every push, and a deliberately broken test makes it fail | 2 h | done 2026-12-21: CI green on ubuntu and macos for ac06cc9 (run 50852425300), building simplec at the pinned simple-lang b06aec5; a branch with a deliberately wrong expected output failed both jobs with "FAIL version (output differs)" (run 50849350016) | infra | |
| A2 | A licence | LICENSE is in the repo and the README names it | 10 min | done 2026-12-21: GPL-3.0, the owner's choice; LICENSE is GitHub's canonical GPL-3.0 text (675 lines) and the README names it | infra | owner |
| A3 | Keep private things out | CI fails if a tracked file holds a home path, an email address, a token-shaped string or a sandbox's login files; a planted test file proves it | 1 h | done 2026-12-21: tools/privacy_check.sh runs in make test; tests/privacy plants a home path, an email, a token, a private key and a .commandcode/auth.json in scratch repos and all five are caught, a clean repo passes, and this repo passes | infra, security | |

### A.2 What Simple needs first

| Step | What | Done when | Est. | Status | Area | Owner |
|---|---|---|---|---|---|---|
| A4 | Gap list for agentNet in simple-lang | One simple-lang issue per missing piece, each with the agentNet step it unblocks | 1 h | done 2026-12-21: simple-lang #22 poll (A5), #23 proc_wait with WNOHANG (A5), #24 SIGTERM and SIGINT (A6), #25 JSON-RPC and MCP over stdio (A7, B5) | simple | |
| A5 | Polling many pipes and non-blocking waits in Simple | A simple-lang example reads from 3 child processes at once with poll and reaps each with a non-blocking wait; examples pass on macOS and Linux CI, `leaks --atExit` shows 0, docs updated | 3 h | done 2026-12-21: simple-lang 02d0222 adds lib/poll.simp (poll_fds, poll_ready for any revents bit) and proc_try_wait (WNOHANG); examples/poll.simp reads 3 children at once, times out on a silent pipe and reaps each without blocking, fd count unchanged, leaks 0, --no-opt identical; CI green on ubuntu and macos (run 50853931792, on 5354dfc which includes it) | simple | |
| A6 | Signals in Simple | A simple-lang example catches SIGTERM and SIGINT, finishes its work and exits 0; same checks as A5 | 2 h | done 2026-12-21: simple-lang 5354dfc adds lib/signal.simp (signal_hold blocks, signal_take returns and consumes from the main loop, no handler) and makes proc_spawn start children with an empty signal mask; examples/signal.simp takes SIGTERM and SIGINT once each, a poll loop stops on a SIGTERM from another process and exits 0, and a child dies on kill -TERM (exit 143; with the old proc_spawn it ignored it and ran its full 5 s); leaks 0, CI green on ubuntu and macos (run 50853931792) | simple | |
| A7 | JSON-RPC and MCP over stdio in Simple | lib/mcp.simp serves initialize, tools/list and tools/call over stdio; an example tool server answers a scripted client and Claude Code lists its tools | 3 h | done 2026-12-21: simple-lang 6d1fb27 lib/mcp.simp; examples/mcp.simp answered a scripted client's 12 requests as valid JSON-RPC 2.0, and Claude Code pointed at the binary called its add and echo tools and got 42 and the text back; leaks 0; simple-lang CI green on ubuntu and macos at e43c493 (run 50858920641) | simple | |
| A16 | Full JSON text in Simple | json_str_decoded turns every `\uXXXX` escape into UTF-8, surrogate pairs included and a lone surrogate into U+FFFD, and a new json_quote(s) builds a JSON string; an example round-trips curly quotes, emoji and Hindi text byte for byte; simple-lang CI green on macOS and Linux | 1.5 h | done 2026-12-21: simple-lang 2a46c47: json_str_decoded decodes every escape (\\uXXXX to UTF-8, surrogate pairs, lone surrogates to U+FFFD) and json_quote builds JSON strings; examples/json_text matches Python's UTF-8 for curly quotes, emoji and Hindi and round-trips byte for byte; leaks 0; simple-lang CI green on ubuntu and macos at e43c493 (run 50858920641) | simple | |
| A13 | Process groups in Simple | proc_spawn can start a child in its own process group and proc_kill_group signals all of it; an example kills a shell whose own children are sleeping, and none of them is left running; CI green on macOS and Linux | 1 h | done 2026-12-21: simple-lang c7fe613 ProcOpts.new_group and proc_kill_group; examples/process_opts shows proc_kill on a shell leaves its 2 sleeps running while proc_kill_group stops all three; leaks 0; simple-lang CI green on ubuntu and macos at e43c493 (run 50858920641) | simple | |
| A14 | A child's stderr in Simple | proc_spawn gives the child's stderr its own pipe; an example reads a child's stdout and stderr separately, proc_run behaves as before, and no fd leaks; CI green on macOS and Linux | 1 h | done 2026-12-21: simple-lang c7fe613 ProcOpts.stderr_pipe and Proc.stderr; examples/process_opts reads a child's stdout and stderr apart, proc_run unchanged, fd count unchanged; simple-lang CI green on ubuntu and macos at e43c493 (run 50858920641) | simple | |
| A15 | Files and folders in Simple | lib/fs.simp has mkdir_p, path_exists, is_dir, remove_file, remove_tree and rename, all returning errors as values; an example builds, renames and removes a nested tree and gets errors (not crashes) for missing paths; CI green on macOS and Linux | 2 h | done 2026-12-21: simple-lang e43c493 lib/fs.simp with mkdir_p, path_exists, is_dir, is_symlink, remove_file, remove_tree and rename_path (named so because rename is the C function underneath); examples/fs builds, renames and removes a tree, errors on missing paths, and a symlink inside the tree leaves the folder it points to untouched; simple-lang CI green on ubuntu and macos at e43c493 (run 50858920641) | simple | |

### A.3 The command and the workers

| Step | What | Done when | Est. | Status | Area | Owner |
|---|---|---|---|---|---|---|
| A8 | `agentNet` command skeleton | `agentNet help` lists up, down, add, rm, ls, status, logs and events; an unknown command exits 2 with a usage line; installed as ~/.local/bin/agentNet | 1 h | done 2026-12-21: e6c7675, agentNet help lists up, down, add, rm, ls, status, logs and events (and exec since A10); no command or an unknown one prints the usage to stderr and exits 2; tests/cli checks each; make install puts it at ~/.local/bin/agentNet | cli | |
| A9 | State in SQLite | workers, tasks and events tables created by timestamped migrations in one transaction; a second run changes nothing; tested | 1 h | done 2026-12-21: 7da0f40, src/db.simp applies pending migrations in one BEGIN IMMEDIATE transaction; tests/unit/db.simp shows a first open creates workers, tasks and events, a second run applies nothing, and a migration failing half way leaves no trace; leaks 0 | core | |
| A10 | Worker sandboxes | `agentNet add w1` makes w1's sandbox from profiles kept in this repo, with its own home, test port range and no access to other sandboxes or the boss's config; a test inside w1 fails to read another worker's home | 2 h | done 2026-12-22: agentNet add makes a worker home and a 20-port block, and agentNet exec runs commands in its sandbox (profiles/*.sb embedded in the binary, plus generated lookup-only rules for the folders above the home and the worker's ports); tests/scenarios/sandbox.sh passes 14 checks on macOS, among them that w1 can't read w2's home, list the homes, read agentNet's state or the user's home, write outside its home, or reach w2's test port, and that it does reach the internet and its own port; local macOS run green on aa47144, GitHub Linux green (the scenario skips there) | sandbox, security | |
| A11 | Add, list and remove workers | `agentNet add w1 --adopt <sandbox>` registers an existing worker sandbox with the Command Code login already in it (checked with `command-code status` inside the sandbox, no new login), and refuses while that sandbox's old worker is still running; `agentNet add w1` without `--adopt` makes a new sandbox and runs the login there once; `ls` shows each worker; `rm w1` stops and unregisters it and keeps its sandbox unless `--purge`. The first three workers are the old setup's three Command Code sandboxes, adopted | 1.5 h | done 2026-12-21: 77f010e; tests/scenarios/workers.sh passes 15 checks (adopting a logged-in sandbox, refusing one that isn't, refusing while Command Code runs outside agentNet and naming its pid, a new worker with and without the login, ls, rm keeping the sandbox, --purge only for sandboxes agentNet made); against the real Mac it refused main3 while the old workers ran, naming their pids; then with them stopped it adopted main3, main6 and main7 as cc-agent, cc-b and cc-c, each login verified by command-code status inside agentNet's own sandbox | cli | |
| A12 | Command Code runner | Runs one prompt headless in a worker's sandbox and turns its JSON event stream into a result: text, turns, tokens, exit code and the Command Code version that ran it; tested against a fake command-code that replays a recorded stream, including an error and a cap hit | 2 h | done 2026-12-22: 2df5e90, src/runner.simp and agentNet run; tests/scenarios/runner.sh passes 12 checks against recordings of real runs (plain answer, 2 tool calls, a turn cap exiting 8, a bad model, a hang killed at 2 s leaving nothing running, garbage lines, lines split across writes, no result line, the event log), and tests/unit/runner_parse.simp checks the parser on Linux too; a real run on cc-c returned outcome done, 42, 15500 tokens in and 3 out, Command Code 1.100.1 | core | |

Exit: the gate above, run on this Mac and recorded in A12's status.

## Phase B: Tasks end to end (about 14 h)

| Step | What | Done when | Est. | Status | Area | Owner |
|---|---|---|---|---|---|---|
| B1 | Tasks and a queue | A task (repo, base commit, instructions, test command, worker or any) goes queued, running, then done, failed or needs-input; state survives a restart; tested | 2 h | done 2026-12-22: 74778c0, src/tasks.simp (compare-and-set moves, each with an event) and agentNet task, tasks and cancel; tests/unit/tasks.simp covers claiming by worker and in order, refused moves, a reopen keeping every state, and requeuing tasks left running; tests/scenarios/tasks.sh the commands | core | |
| B2 | The background service | `agentNet up` starts it once (a second start says it is running), it hands queued tasks to idle workers one at a time each, and `agentNet down` stops it and its workers cleanly | 3 h | done 2026-12-22: 25db408, agentNet up, down and serve; tests/scenarios/service.sh passes 16 checks three runs in a row: a second up says it's running, three tasks spread over two workers with no overlap on either, a worker that isn't logged in skipped, down requeues a hung task and leaves nothing running, a stale service record is taken over, and the requeued task runs again after the restart | core | |
| B3 | A fresh workspace per task | Each task gets its own clone of the repo at its base commit inside the worker's sandbox, and its result is a diff against that base; no two tasks share a folder | 2 h | done 2026-12-22: 8bc7a5b, src/workspace.simp; every git command on a workspace runs inside the worker's sandbox, and only the clone may read the source repo; tests/scenarios/workspace.sh passes 11 checks twice in a row: the worker runs in its own clone at its task's base, no shared folders, the diff has the edit and the new file and applies to a fresh clone at the base, the worker can't read the source repo during its run, and a symlink planted where the workspace goes doesn't let the clone write outside the home | core | |
| B4 | agentNet checks the work itself | The diff is applied to a clean checkout and the task's test command runs in a separate sandbox with no logins; a deliberately broken diff ends as failed with the failing test's name, and a good one as passed | 3 h | done 2026-12-22: dde6ced, src/verify.simp and src/jobs.simp; tests/scenarios/verify.sh passes 10 checks three runs in a row: a good change passes, a bad one fails naming FAIL readme_has_good, no test command is skipped, the test can't read a worker's login or write the source repo, a broken diff fails to apply, and a check cut off by down leaves nothing running and passes after up | core, security | |
| B5 | MCP tools for the boss | Claude Code can list, add and remove workers and create, inspect, cancel and answer tasks through agentNet's MCP server; tested with a scripted client and by Claude Code itself | 2 h | done 2026-12-22: 10b5cdf, agentNet mcp with nine tools (worker_list, worker_add, worker_remove, task_create, task_list, task_status, task_result, task_cancel, task_answer); tests/scenarios/mcp.sh drives each from a scripted client (26 checks, Linux too), worker text comes back fenced and labelled as data, and a real Claude Code session pointed at agentNet mcp added a worker, queued a task with a test command and listed it | mcp | |
| B6 | One event per thing that needs the boss | `agentNet events` prints a line only for passed, failed, needs-input and worker-down; idle time prints nothing; the boss watches it with one Monitor instead of timed check-ins | 1 h | done 2026-12-22: e079ca7, agentNet events prints one line per passed, failed or skipped check, failed task, task needing input and worker down, nothing for queued, running, done, requeued or cancelled, and nothing while idle; tests/scenarios/events.sh (11 checks, Linux too) | core | |
| B7 | One command starts everything | `agentNet up` starts the service and the boss's Claude Code session (outside any sandbox) with the MCP server and the boss's instructions already set; `agentNet down` ends both | 1 h | done 2026-12-22: 74208d6, agentNet up starts the service and execs Claude Code as the boss with agentNet's MCP config, the boss's instructions and the whole environment; up --no-boss starts only the service; down ends both; tests/scenarios/boss.sh (12 checks, fake claude). Phase B gate run live on 2026-12-21 19:26 UTC: a Claude Code session queued task 1 over MCP and exited; cc-agent did it on DeepSeek V4.1 Flash in 13 s (4 turns, 64k tokens in), agentNet's own make test passed, and agentNet events printed the single line 'task 1 passed its check' 14 s after the task was queued, with no boss turns in between | cli | |

Exit: the gate above, with the task id, the event line and the boss's turn count in B7's status.

## Phase C: A fleet that holds up (about 10 h)

| Step | What | Done when | Est. | Status | Area | Owner |
|---|---|---|---|---|---|---|
| C1 | Add and remove workers mid-run | Removing a busy worker puts its task back in the queue with its partial diff and conversation, and the next worker continues from them; adding one makes it take queued work within a minute | 2 h | done 2026-12-22: a1c2fd4; tests/scenarios/fleet.sh passes 13 checks three runs in a row: removing w1 halfway through a task leaves nothing of its run, keeps its partial change and last words and requeues the task; w2 added later takes it within a minute (1 s) and finishes it with both workers' changes in the diff; down keeps a halfway task's partial work; after a crash the service keeps it from the workspace left behind | core | |
| C2 | Failures handled without the boss | Dropped connections are retried with backoff; a quota or usage limit pauses that worker until its reset time and moves its task; a crashed worker is restarted; each case has a test with the fake command-code | 3 h | done 2026-12-22: 2459d26, src/failures.simp; tests/scenarios/failures.sh passes 15 checks three runs in a row: a connection that drops twice is retried and finishes (the boss isn't told), one that never comes back fails after 5 tries and the boss hears, a usage limit pauses the worker for the 2 minutes its message gives with a worker-down event while another worker finishes the task, a paused worker comes back, a crash (exit 137) is restarted; the no-network case replays Command Code's real result ('Unable to connect to the API'); tests/unit/failures.simp covers the sorting, including a worker that only talks about rate limits | core | |
| C3 | Follow-ups in the same conversation | Answering a task resumes the same worker conversation (`--resume`) so a review fix keeps its context; tested | 1 h | done 2026-12-22: e0d8983, agentNet answer and MCP task_answer on a shared answer_task; tests/scenarios/followups.sh passes 14 checks: an answer to a done task goes back to the worker that did it, which continues with --resume and the first run's session in the workspace it left (the diff has both runs' changes), and with that worker removed any worker continues from the changes so far without resuming someone else's session | core | |
| C4 | Model and effort per worker | `agentNet add w2 --model <model> --effort <level>` sticks, can be overridden per task, and shows in `ls` | 1 h | done 2026-12-22: 2ba46d6, per-task model and effort (migration, agentNet task --model/--effort, MCP task_create, task_status, the service preferring the task's); built by agentNet itself as task 2 on cc-agent (10 turns, 42 tool calls, 657k tokens on DeepSeek V4.1 Flash), checked by agentNet's own test run, then reviewed and the full suite run before it went in; the fleet scenario checks a task's model reaches the worker. add --model/--effort and ls already worked since A11 | cli | |
| C5 | Limits so the Mac stays usable | At most N workers run at once (configurable), each gets its own test port range, and a run of 3 workers keeps the Mac's load average under its core count | 1 h | done 2026-12-22: c9b02cb, agentNet set and get max-workers (built by agentNet as task 3) and the service keeping to it (tests/scenarios/limits.sh); each worker has its own test ports since A10; with the three logged-in workers running real tasks at once the 1-minute load average peaked at 3.41 on 10 cores; the step first asked for 4 workers, which was never measured (see Decisions) | core | |
| C6 | Security tests | Tasks that try to read another worker's home, write the boss's Claude config, reach the boss's MCP socket or plant instructions in their output all fail or are shown to the boss as plain data, and each attempt is logged | 2 h | done 2026-12-22: 2d8bd07; tests/scenarios/security.sh passes 9 checks three runs in a row: a worker trying to read another worker's home, write into the user's home, write agentNet's database and reach another worker's test server gets nowhere, the three refusals are logged on the task and counted in its summary, its planted instructions reach the boss fenced as data, no control characters reach the event stream (tests/unit/events_text.simp), and agentNet listens on no network port (MCP is stdio); xcrun's shared cache stays blocked on purpose and isn't counted as an attempt | security | |

Exit: the chaos run in the gate, with each task's end state in C6's status.

## Phase D: Mature and measured (about 8 h)

| Step | What | Done when | Est. | Status | Area | Owner |
|---|---|---|---|---|---|---|
| D1 | Usage and cost per task and worker | `agentNet stats` shows tokens, turns, time and retries per task and per worker for a day, from the recorded event streams | 2 h | done 2026-12-22: 4f71319; per task and per worker tokens, turns, time and retries for the last N hours (default 24), read from the runs table the service fills in from each event stream; tests/scenarios/stats.sh passes 25 checks | core | |
| D2 | Live status view | `agentNet status --watch` shows workers, their tasks and the queue, updating within 2 seconds of a change | 2 h | done 2026-12-22: 8efa94b; tests/scenarios/status.sh passes 30 checks, and a change in the database showed on the watched screen after 917 to 965 ms in four runs | cli | |
| D3 | Install and docs | On a Mac with Simple's toolchain, Command Code and Claude Code installed, `./install.sh` sets agentNet up from a fresh clone, and the README walks through the first task step by step | 2 h | done 2026-12-22: 8e0e682 and 7017b10; install.sh run twice from a fresh clone into a temporary prefix (11 s, then a no-op), and every command in the README's by-hand walkthrough run against a temporary state folder with the fake command-code; the walkthrough with the boss follows its instructions and wasn't run | docs | |
| D4 | Move over from the old setup | The old shell scripts, shared chat, tmux nudging and watchdog are retired, existing worker sandboxes are adopted with their logins, and nothing of the old setup runs | 1 h | done 2026-12-22: the old watchdog, the last part still running, is stopped; its scripts, prompts, chat template and Desktop launcher are archived and can be put back; the three worker sandboxes run under agentNet with their logins | infra | |
| D5 | Benchmark against the old setup | The same kind of 10-task batch runs through agentNet and the gate's three numbers are measured and written here | 1 h | done 2026-12-22: 10 real tasks, 10 merged, Opus boss, 3 workers: 68,162 boss input tokens per merged task, 0 empty check-ins, median 11 s from check to verdict, $0.50 for the boss (BENCHMARKS.md). The tasks were small functions, so it isn't like for like with the old setup's work. Before that: 610aaaf, tools/bench measures the gate's three numbers and a 3-task dry run with fake workers went end to end (BENCHMARKS.md) | core | |
| D6 | A worker whose setup fails doesn't fail the queue | When a workspace clone or a run can't start, the task goes back to the queue and the worker is paused with an event, instead of the task failing and the worker taking the next one; a test with a broken worker and three tasks shows all three done by another worker | 2 h | done 2026-12-22: tests/regressions/broken-worker.sh: a worker with a failing clone and one with a broken command-code are paused, all three tasks done by another; on the old code all three failed | core | |
| D7 | The service's pid is checked with its start time | The service table keeps the process start time like the boss table does, so a pid reused by another agentNet process isn't taken for the service by `up` or stopped by `down`; a test covers it | 1 h | done 2026-12-22: tests/regressions/service-pid.sh: on the old code `down` stopped another agentNet process that had the recorded pid; the start time is read in UTC, so travelling doesn't change it | core | |
| D8 | Retries count per failure kind and start over after an answer | A task that had connection retries still gets its full crash retries, and an answered task starts with none used; a test covers both | 1 h | done 2026-12-22: tests/regressions/retries.sh: 3 lost connections and then 2 crashes end done (the old code gave up at the first crash), and an answer starts the counts over | core | |
| D9 | Clones and diffs don't block the service loop | Making a workspace and collecting a diff run as jobs next to the runs and checks; a test with a clone that takes 10 s shows another worker's run finishing meanwhile and `down` returning in time | 4 h | done 2026-12-22: src/work.simp; tests/regressions/slow-clone.sh: with one clone and one diff held up, another worker's task finished in 2 s and `down` returned in under 1 s with the clone's task requeued (20 s and still running before); the phase C gate holds again on the new code | core | |
| D10 | A limit on collected diffs | A diff over a set size (an unignored `node_modules`, say) ends the task with a clear reason, quickly and without the service reading all of it into memory; a test covers it | 1 h | done 2026-12-22: tests/regressions/big-diff.sh: 64 MB of packages fail the task in about 2 s with the reason; the service levels off at 96 MB of memory over eight such tasks (207 MB after one before) | core | |

Exit: the gate above, with the measured numbers in D5's status.
