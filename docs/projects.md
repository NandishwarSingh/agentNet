# Projects: several workers on one thing

A task on its own gets a fresh clone and gives back a diff. That's fine until
two tasks touch each other: neither worker sees what the other is doing, and
you find out when the second diff doesn't apply, or applies and is wrong.

In a project the workers share one branch. Each has its own copy of it, and the
copy follows the branch while the worker works. When somebody's change touches
something a worker relies on, the worker is stopped before its next write and
shown the change.

```mermaid
sequenceDiagram
    participant A as Worker A
    participant L as Landing line
    participant B as Worker B
    B->>B: reads helper.py
    A->>L: agentNet land "format_price takes the currency now"
    L->>L: merge, test, move the branch
    B->>B: about to write cart.py
    Note over B: write refused, the change is shown,<br/>helper.py is already merged into B's copy
    B->>B: writes cart.py to fit
    B->>L: agentNet land "the cart"
```

## Starting one

From a session, say what you want built and that the team should do it. A session
can't hand out code any other way: a task for a repo joins the project that's
being worked on there, or starts one. For more than one piece it's better to
start the project first, with a goal, a setup and a test.

`agentNet task` in a terminal still makes a task on its own copy unless you give
it `--project`. By hand:

```sh
agentNet project new shop --repo . --setup "pnpm install" --test "pnpm test" "A shop that sells in several currencies"
agentNet project shop decide Money "prices are whole cents, never floats" "floats round badly"
agentNet task "Write src/currency.ts: ..." --project shop --title "Currencies"
agentNet task "Write src/cart.ts: ..." --project shop --title "Cart"
agentNet task "Write the receipt page ..." --project shop --title "Receipt" --after 2
agentNet project shop          # everything about it on one page
agentNet project shop diff     # what it made, as one diff to read and apply
```

The branch is in a repository of agentNet's own (`~/.agentnet/projects/<n>/team.git`).
Yours is copied from once and never written to.

`--test` is what every part has to pass before the others get it, so a quick
one is better than a complete one. A task's own `--test` is run as well, with
its last part. `--after` holds a task back until those tasks are finished and
passed.

## What a worker knows

It starts with one page made for its piece: the goal, the other pieces with who
does them and how far they are, what has been settled, and what earlier workers
found out. The page is kept short on purpose. The rest comes when it matters:

- Changes to files it has read or changed, or that take away or rename a
  function or type its own files use. A change to anything else is merged in
  silence.
- Decisions, and answers to its questions.
- That another worker started changing the same file.
- How its own parts did in their check.

What it hears comes with the result of its next tool call. If it's about to
write something first, that write is refused, with the news as the reason, and
nothing is lost: the worker looks and writes again. This is what one sees (from
`tests/team/test_hook.py`):

```text
The team's code changed under you, and your copy now has it merged in:
- w2, piece 12 (Currencies): format_price takes the currency now, so shops can sell in more than one
It touches files you've read or changed: helper.py
...the diff of helper.py...
Nothing was written. Look at this first, read the file again if it changed, then make your edit so that it fits.
```

This works through hooks, which both Command Code and Claude Code call around
every tool. The hook is `agentNet hook`, runs in the worker's sandbox and asks
no model anything. Reading through the shell is seen when the command or its
output names the file, so a file read in an unusual way can slip past. The
test on the way in is what catches the rest.

A worker has four commands: `agentNet land "<what and why>"` hands in a part,
`ask` asks you, `learned` writes a sentence down for whoever comes next, and
`team` shows the page again as it is now. It doesn't commit or push.

## The landing line

Parts go in one at a time per project:

1. The part is merged onto the branch's newest commit, as git objects, without
   running anything.
2. If it brings in something that runs by itself (`setup.py`, a `package.json`
   script, a git hook, a build script), names a place logins are kept, or adds
   a binary, it's held for the boss. `agentNet landing 7 let-in`, or
   `turn-down "<why>"`.
3. The tests run on that exact commit, in a sandbox without logins.
4. The branch moves to the commit that was tested, and every worker's copy
   follows.

A part that can't be merged or fails goes back to its worker with the output,
and nobody else gets it. When it was the worker's last part, its conversation
is picked up again to fix it, twice at most. Then it's yours.

When two workers change the same lines, the one who comes second gets both
versions in the file, marked, and settles it: it knows what it was doing there.

## Setup is done once

`--setup` runs in a sandbox of its own, once. After that each worker's copy and
each check start from a copy of the result, which on APFS takes no space or
time until files in it change, however big `node_modules` or `target` is. Paths
that the setup wrote down (a virtual environment, an editable install) are
changed to the new place. The copy is made again when the branch has moved, at
most every 15 minutes.

Files that the setup makes and `.gitignore` doesn't cover aren't counted as a
worker's change.

If the setup fails, the tasks wait and you're told why. Fix it with
`agentNet project shop set setup "<cmd>"`.

## Long pieces

A task on its own is stopped after 30 minutes. A piece isn't, as long as it gets
somewhere: when no file has changed for 20 minutes, or a run is out of turns, a
fresh run goes on in the same copy with a note on where things stand. Two runs
in a row that change nothing end it, and so do 4 hours in all.

## Talking to a worker that's working

`agentNet answer 3 "Use tabs"` reaches a running task at its next step, in a
project or not. `agentNet project shop decide ...` reaches all of them. A
question a worker asked with `agentNet ask` shows up in `agentNet wait` and
`agentNet events`, and it goes on with whatever doesn't depend on the answer.

## When not to split the work

This is about several workers. One worker in a project is fine, and has no
30-minute limit.

- For a small thing. One worker used the fewest tokens and got the same result
  ([BENCHMARKS.md](../BENCHMARKS.md)).
- When nobody has thought about how the thing is divided. Workers follow a plan
  well and make a poor one, so settle names, formats and who owns which file
  before you queue.
