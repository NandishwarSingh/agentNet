# agentNet

A harness for running a small team of coding agents on one Mac. One Claude
Code session is in charge. Command Code workers do the tasks, each in its own
sandbox, and you can add or remove workers while it runs.

```
agentNet up            start the service and the boss session
agentNet add w1        new worker (asks you to log in to Command Code once)
agentNet ls            workers, their models and sandboxes
agentNet status        workers, what they're doing, the queue (--watch keeps it live)
agentNet rm w1         stop and remove a worker
agentNet down          stop everything
```

The boss talks to agentNet through MCP tools: create a task, check it, read
the result, answer a worker, cancel. Workers run Command Code headless, so
there's no screen scraping or typing into terminals. Every task gets a fresh
clone at a fixed commit, and agentNet runs the task's tests on the diff in a
separate sandbox before the boss ever looks at it. The boss only hears about
a task when it passed, failed, needs an answer, or its worker went down.

It's written in [Simple](https://github.com/NandishwarSingh/simple-lang).

Licence: GPL-3.0, see [LICENSE](LICENSE).

Status: being built. The plan, with every step and how it gets checked, is in
[PLAN.md](PLAN.md) and mirrored to the issues.
