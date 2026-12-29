#!/usr/bin/env python3
"""The benchmark's boss loop (run.sh starts it; python3 standard library only).

Turn 1 asks a headless Claude Code boss to queue the batch with task_create.
After that the boss is woken only by lines from `agentNet events`: each turn
resumes the same session (--resume) with the lines that came in since its
last turn as the prompt. Lines that arrive while a turn runs wait for the
next one, as they would in an interactive boss's Monitor.

Written to the results folder:
  turns.jsonl      one record per boss turn: what woke it, start and end,
                   token usage, cost, tool calls, permission denials
  turn-NN.ndjson   the turn's stream-json output, each line with the time
                   it arrived ({"t": ms, "msg": ...})
  events.log       every line agentNet events printed, with the time it was
                   read and whether it went to the boss
  tasks.json       each bench task at the end: its events, worker runs and
                   whether its diff is in the repo (and from which commit)
  run.json         settings and how the run ended
"""

import argparse
import json
import os
import re
import select
import sqlite3
import subprocess
import sys
import tempfile
import threading
import time

CHECK_KINDS = ("verified", "verify-failed", "verify-skipped", "verify-unsure")

BENCH_NOTE = """\
This session is a benchmark run, driven by a harness instead of a person.
- The harness watches `agentNet events` for you. Each line it prints comes to you as your next message, so don't start a Monitor, don't sleep or poll, and end your turn once you've dealt with the lines in front of you.
- Every task is for the repository at {repo}. Commit there; don't push.
- Each task's diff is also saved as {state}/tasks/<task id>/changes.diff. After reading it with task_result, apply that file with git apply and commit.
- Your Bash here can only run git apply, add, commit, status, diff, log and show; a command that runs anything else is refused as a whole. agentNet has already run each task's tests in its own sandbox, so don't run the code yourself.
- Nobody is watching during the run, so don't ask questions: for each task, apply it, send it back with task_answer, or cancel it, and move on.
"""

PLAN_PROMPT = """\
Here's a batch of {n} coding tasks for the repository at {repo}. Queue every one of them now with task_create: repo {repo}, the instructions exactly as written below, and the test command given for each in task_create's test argument. Leave base, worker, model and effort out. Then end your turn: agentNet's event lines will come to you as they happen.
"""

# What the boss may do without asking: agentNet's MCP tools and the git
# commands that apply a diff and commit it. Everything else is denied
# (--permission-mode dontAsk).
ALLOWED_TOOLS = [
    "mcp__agentNet",
    "Bash(git apply *)",
    "Bash(git add *)",
    "Bash(git commit *)",
    "Bash(git status *)",
    "Bash(git diff *)",
    "Bash(git log *)",
    "Bash(git show *)",
]


def now_ms():
    return int(time.time() * 1000)


def log(msg):
    sys.stderr.write("bench: " + msg + "\n")
    sys.stderr.flush()


class Events:
    """`agentNet events`, read without blocking."""

    def __init__(self, agentnet, env):
        self.p = subprocess.Popen([agentnet, "events"], stdout=subprocess.PIPE, env=env)
        self.buf = b""
        self.ended = False

    def read(self, wait_s):
        """Lines that are ready, waiting up to wait_s for the first."""
        lines = []
        deadline = time.time() + wait_s
        while True:
            left = max(0.0, deadline - time.time())
            ready, _, _ = select.select([self.p.stdout], [], [], left if not lines else 0)
            if not ready:
                break
            chunk = os.read(self.p.stdout.fileno(), 65536)
            if not chunk:
                self.ended = True
                time.sleep(left)
                break
            self.buf += chunk
            while b"\n" in self.buf:
                line, self.buf = self.buf.split(b"\n", 1)
                lines.append(line.decode("utf-8", "replace"))
        return lines

    def stop(self):
        self.p.terminate()
        try:
            self.p.wait(5)
        except subprocess.TimeoutExpired:
            self.p.kill()


def model_input(usage, since_last):
    """Input tokens of one claude -p run: uncached, cache reads and cache
    writes. On a resumed session the result's modelUsage and
    total_cost_usd add up every run of the session so far, so only the
    per-run fields are used: model_usage_since_last_result (every model,
    side calls included), else usage (the main model)."""
    if since_last:
        tin = sum(m.get("inputTokens", 0) for m in since_last.values())
        cread = sum(m.get("cacheReadInputTokens", 0) for m in since_last.values())
        cwrite = sum(m.get("cacheCreationInputTokens", 0) for m in since_last.values())
        out = sum(m.get("outputTokens", 0) for m in since_last.values())
    else:
        tin = usage.get("input_tokens", 0)
        cread = usage.get("cache_read_input_tokens", 0)
        cwrite = usage.get("cache_creation_input_tokens", 0)
        out = usage.get("output_tokens", 0)
    return {"uncached": tin, "cache_read": cread, "cache_write": cwrite,
            "total": tin + cread + cwrite, "output": out}


def call_total(u):
    return u.get("input_tokens", 0) + u.get("cache_read_input_tokens", 0) + u.get("cache_creation_input_tokens", 0)


def short_input(name, inp):
    if name.startswith("mcp__agentNet__"):
        keep = {k: v for k, v in inp.items() if k in ("id", "state", "name", "worker", "test")}
        if "text" in inp:
            keep["text"] = inp["text"][:200]
        if "instructions" in inp:
            keep["instructions"] = inp["instructions"][:80]
        return keep
    if name == "Bash":
        return {"command": inp.get("command", "")[:300]}
    return {k: str(v)[:120] for k, v in inp.items()}


class Boss:
    def __init__(self, a, out):
        self.a = a
        self.out = out
        self.session = ""
        self.n = 0
        self.cost = 0.0           # this benchmark's boss runs, summed
        self.session_cost = 0.0   # the session's own running total, as claude reports it
        self.cfg = os.path.join(out, "mcp.json")
        with open(self.cfg, "w") as f:
            json.dump({"mcpServers": {"agentNet": {"command": a.agentnet, "args": ["mcp"],
                                                   "env": {"AGENTNET_HOME": a.state}}}}, f)
        with open(a.instructions) as f:
            self.system = f.read().rstrip() + "\n\n" + BENCH_NOTE.format(repo=a.repo, state=a.state)
        with open(os.path.join(out, "boss-system-prompt.txt"), "w") as f:
            f.write(self.system)

    def command(self):
        a = self.a
        cmd = [a.claude, "-p", "--output-format", "stream-json", "--verbose",
               "--mcp-config", self.cfg,
               "--append-system-prompt", self.system,
               "--permission-mode", "dontAsk",
               "--allowedTools", ",".join(ALLOWED_TOOLS),
               "--add-dir", os.path.join(a.state, "tasks"),
               "--max-turns", str(a.max_turns)]
        if a.boss_config == "isolated":
            cmd += ["--strict-mcp-config", "--setting-sources", "project"]
        if a.model:
            cmd += ["--model", a.model]
        if a.effort:
            cmd += ["--effort", a.effort]
        if a.turn_budget:
            cmd += ["--max-budget-usd", str(a.turn_budget)]
        if self.session:
            cmd += ["--resume", self.session]
        return cmd

    def turn(self, trigger, prompt, lines):
        self.n += 1
        n = self.n
        rec = {"n": n, "trigger": trigger, "lines": lines, "prompt_chars": len(prompt),
               "started_ms": now_ms(), "resumed": self.session}
        raw_path = os.path.join(self.out, "turn-%02d.ndjson" % n)
        err_path = os.path.join(self.out, "turn-%02d.err" % n)
        tools = {}
        calls = {}   # API calls, by message id: their usage, for a cross-check
        result = None
        init = None
        with open(raw_path, "w") as raw, open(err_path, "w") as err:
            p = subprocess.Popen(self.command(), cwd=self.a.repo, stdin=subprocess.PIPE,
                                 stdout=subprocess.PIPE, stderr=err, text=True)
            p.stdin.write(prompt)
            p.stdin.close()
            timed_out = []
            timer = threading.Timer(self.a.turn_timeout * 60, lambda: (timed_out.append(1), p.kill()))
            timer.start()
            for line in p.stdout:
                t = now_ms()
                try:
                    msg = json.loads(line)
                except ValueError:
                    raw.write(json.dumps({"t": t, "text": line.rstrip("\n")}) + "\n")
                    continue
                raw.write(json.dumps({"t": t, "msg": msg}) + "\n")
                kind = msg.get("type")
                if kind == "system" and msg.get("subtype") == "init":
                    init = msg
                elif kind == "assistant":
                    m = msg.get("message", {})
                    if m.get("id") and m.get("usage"):
                        calls[m["id"]] = m["usage"]
                    for block in msg.get("message", {}).get("content", []):
                        if block.get("type") == "tool_use":
                            tools[block["id"]] = {"name": block.get("name", ""), "t": t,
                                                  "input": short_input(block.get("name", ""), block.get("input") or {})}
                elif kind == "user":
                    content = msg.get("message", {}).get("content", [])
                    if isinstance(content, list):
                        for block in content:
                            if block.get("type") == "tool_result" and block.get("tool_use_id") in tools:
                                tr = tools[block["tool_use_id"]]
                                tr["done_t"] = t
                                tr["is_error"] = bool(block.get("is_error"))
                                body = block.get("content")
                                if isinstance(body, list):
                                    body = " ".join(b.get("text", "") for b in body if isinstance(b, dict))
                                tr["result_start"] = str(body)[:160]
                elif kind == "result":
                    result = msg
            code = p.wait()
            timer.cancel()
        rec["ended_ms"] = now_ms()
        rec["exit"] = code
        rec["timed_out"] = bool(timed_out)
        rec["tools"] = sorted(tools.values(), key=lambda x: x["t"])
        if init:
            rec["model"] = init.get("model")
            rec["mcp_servers"] = init.get("mcp_servers")
            rec["claude_code_version"] = init.get("claude_code_version")
            rec["permission_mode"] = init.get("permissionMode")
        if result:
            self.session = result.get("session_id") or self.session
            usage = dict(result.get("usage") or {})
            usage.pop("iterations", None)
            rec["subtype"] = result.get("subtype")
            rec["is_error"] = result.get("is_error")
            rec["num_turns"] = result.get("num_turns")
            rec["api_calls"] = len(calls)
            rec["usage"] = usage
            since = result.get("model_usage_since_last_result") or {}
            rec["model_usage"] = since
            rec["input"] = model_input(usage, since)
            rec["stream_input"] = sum(call_total(u) for u in calls.values())
            session_total = result.get("total_cost_usd") or 0.0
            if since:
                rec["cost_usd"] = sum(m.get("costUSD", 0) for m in since.values())
            else:
                rec["cost_usd"] = max(0.0, session_total - self.session_cost)
            self.session_cost = session_total
            rec["duration_ms"] = result.get("duration_ms")
            rec["permission_denials"] = result.get("permission_denials") or []
            rec["final_text"] = (result.get("result") or "")[:2000]
            self.cost += rec["cost_usd"]
        else:
            # killed or crashed before its result line: count what the
            # stream shows it used
            rec["subtype"] = "no result"
            summed = {}
            for u in calls.values():
                for k in ("input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens", "output_tokens"):
                    summed[k] = summed.get(k, 0) + u.get(k, 0)
            rec["input"] = model_input(summed, {})
            rec["api_calls"] = len(calls)
            rec["stream_input"] = sum(call_total(u) for u in calls.values())
            rec["cost_usd"] = 0.0
            with open(err_path) as f:
                rec["stderr"] = f.read()[-2000:]
        rec["session_id"] = self.session
        with open(os.path.join(self.out, "turns.jsonl"), "a") as f:
            f.write(json.dumps(rec) + "\n")
        log("turn %d (%s): %s, %d tokens in, $%.4f, %d tool calls" % (
            n, trigger, rec["subtype"], rec["input"]["total"], rec["cost_usd"], len(rec["tools"])))
        return rec


def db_connect(state):
    db = sqlite3.connect(os.path.join(state, "agentnet.db"), timeout=10)
    db.row_factory = sqlite3.Row
    return db


def bench_tasks(db, repo, since_ms):
    rows = db.execute("SELECT * FROM tasks WHERE repo = ? AND created_at >= ? ORDER BY id",
                      (os.path.realpath(repo), since_ms - 1000)).fetchall()
    return [dict(r) for r in rows]


def settled(db, ids):
    """True when nothing is left to happen on its own: no bench task is
    queued, running, or done and waiting for its check."""
    if not ids:
        return True
    q = ",".join("?" * len(ids))
    busy = db.execute("SELECT count(*) FROM tasks WHERE id IN (%s) AND (state IN ('queued', 'running') "
                      "OR (state = 'done' AND verify = '' AND test_cmd != ''))" % q, ids).fetchone()[0]
    return busy == 0


def bench_id(instructions):
    m = re.search(r"\b(t\d\d)_[a-z]+", instructions) or re.search(r"\bTask (t\d\d)\b", instructions)
    return m.group(1) if m else "?"


def git(repo, *args, env=None):
    return subprocess.run(["git", "-C", repo] + list(args), capture_output=True, text=True, env=env)


def diff_in_commit(repo, commit, diff_path):
    """True if every change in the diff is in the commit's tree."""
    with tempfile.TemporaryDirectory() as d:
        env = dict(os.environ, GIT_INDEX_FILE=os.path.join(d, "index"))
        if git(repo, "read-tree", commit, env=env).returncode != 0:
            return False
        r = git(repo, "apply", "--cached", "--reverse", "--check", "--whitespace=nowarn", diff_path, env=env)
        return r.returncode == 0


def snapshot(db, repo, base, ids, since_ms, out):
    """Each bench task at the end, the boss's commits, and copies of the
    diffs and the repo's log in the results folder."""
    with open(os.path.join(out, "repo-log.txt"), "w") as f:
        f.write(git(repo, "log", "--stat", "--format=commit %H%nDate: %cI%n%n    %s%n").stdout)
    os.makedirs(os.path.join(out, "diffs"), exist_ok=True)
    commits = []
    log_out = git(repo, "log", "--reverse", "--format=%H %ct %s", base + "..HEAD").stdout
    for line in log_out.splitlines():
        sha, ct, subject = line.split(" ", 2)
        commits.append({"sha": sha, "at": int(ct) * 1000, "subject": subject})
    tasks = []
    for t in bench_tasks(db, repo, since_ms):
        if t["id"] not in ids:
            continue
        ev = [dict(r) for r in db.execute("SELECT id, at, kind, worker, detail FROM events WHERE task_id = ? ORDER BY id", (t["id"],))]
        for e in ev:
            e["detail"] = e["detail"][:300]
        runs = [dict(r) for r in db.execute("SELECT * FROM runs WHERE task_id = ? ORDER BY id", (t["id"],))]
        entry = {"id": t["id"], "bench_id": bench_id(t["instructions"]), "state": t["state"],
                 "worker": t["worker"], "test_cmd": t["test_cmd"], "verify": t["verify"].split("\n")[0],
                 "created_at": t["created_at"], "finished_at": t["finished_at"],
                 "instructions": t["instructions"][:300], "events": ev, "runs": runs,
                 "merged": False, "merged_commit": "", "merged_at": 0, "files": []}
        dp = t["diff_path"]
        if dp and os.path.exists(dp) and os.path.getsize(dp) > 0:
            with open(dp, errors="replace") as f:
                text = f.read()
            entry["files"] = sorted(set(re.findall(r"^diff --git a/(\S+) ", text, re.M)))
            with open(os.path.join(out, "diffs", "task-%d.diff" % t["id"]), "w") as f:
                f.write(text)
            if commits and diff_in_commit(repo, "HEAD", dp):
                entry["merged"] = True
                for c in commits:
                    if diff_in_commit(repo, c["sha"], dp):
                        entry["merged_commit"] = c["sha"]
                        entry["merged_at"] = c["at"]
                        break
        tasks.append(entry)
    fleet = [dict(r) for r in db.execute("SELECT id, at, kind, worker, detail FROM events WHERE task_id = 0 AND at >= ? ORDER BY id", (since_ms,))]
    return {"base": base, "commits": commits, "tasks": tasks, "fleet_events": fleet}


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--agentnet", required=True)
    ap.add_argument("--state", required=True)
    ap.add_argument("--repo", required=True)
    ap.add_argument("--tasks-file", required=True)
    ap.add_argument("--count", type=int, default=10)
    ap.add_argument("--out", required=True)
    ap.add_argument("--instructions", required=True, help="boss/instructions.md")
    ap.add_argument("--claude", default="claude")
    ap.add_argument("--model", default="")
    ap.add_argument("--effort", default="")
    ap.add_argument("--max-turns", type=int, default=40, help="agentic turns per boss turn")
    ap.add_argument("--turn-budget", type=float, default=0, help="USD cap per boss turn (claude --max-budget-usd)")
    ap.add_argument("--budget", type=float, default=0, help="stop once the boss has cost this much in all (USD)")
    ap.add_argument("--timeout", type=float, default=120, help="minutes for the whole batch")
    ap.add_argument("--turn-timeout", type=float, default=20, help="minutes for one boss turn")
    ap.add_argument("--max-boss-turns", type=int, default=60)
    ap.add_argument("--boss-config", choices=("isolated", "user"), default="isolated")
    ap.add_argument("--dry-run", action="store_true")
    a = ap.parse_args()
    a.state = os.path.realpath(a.state)
    a.repo = os.path.realpath(a.repo)
    a.agentnet = os.path.realpath(a.agentnet)
    out = a.out
    os.makedirs(out, exist_ok=True)

    with open(a.tasks_file) as f:
        specs = json.load(f)[:a.count]
    base = git(a.repo, "rev-parse", "HEAD").stdout.strip()
    env = dict(os.environ, AGENTNET_HOME=a.state)
    started = now_ms()
    run = {"dry_run": a.dry_run, "started_ms": started, "tasks_asked": len(specs), "model": a.model or "default",
           "effort": a.effort or "default",
           "boss_config": a.boss_config, "max_turns": a.max_turns, "base": base,
           "agentnet_version": subprocess.run([a.agentnet, "version"], capture_output=True, text=True).stdout.strip(),
           "claude_version": subprocess.run([a.claude, "--version"], capture_output=True, text=True).stdout.strip(),
           "allowed_tools": ALLOWED_TOOLS}
    open(os.path.join(out, "turns.jsonl"), "w").close()

    events = Events(a.agentnet, env)   # before turn 1, so no line is missed
    evlog = open(os.path.join(out, "events.log"), "w")
    boss = Boss(a, out)
    db = db_connect(a.state)
    stop = ""
    ids = []
    try:
        prompt = PLAN_PROMPT.format(n=len(specs), repo=a.repo)
        for s in specs:
            prompt += "\nTask %s (test command: %s)\n%s\n" % (s["id"], s["test"], s["instructions"])
        with open(os.path.join(out, "plan-prompt.txt"), "w") as f:
            f.write(prompt)
        boss.turn("plan", prompt, [])
        ids = [t["id"] for t in bench_tasks(db, a.repo, started)]
        run["queued_in_plan_turn"] = len(ids)
        if len(ids) < len(specs):
            stop = "the boss queued %d of %d tasks in its first turn" % (len(ids), len(specs))
        deadline = started + a.timeout * 60000
        idle_since = 0
        while not stop:
            if now_ms() > deadline:
                stop = "timeout after %g min" % a.timeout
                break
            if boss.n >= a.max_boss_turns:
                stop = "max boss turns (%d)" % a.max_boss_turns
                break
            if a.budget and boss.cost >= a.budget:
                stop = "budget of $%.2f spent" % a.budget
                break
            got = events.read(1.0)
            # every task for the scratch repo counts, including any the
            # boss queues again later
            ids = [t["id"] for t in bench_tasks(db, a.repo, started)]
            if events.ended and not got:
                stop = "agentNet events exited (code %s)" % events.p.poll()
                break
            wake = []
            for line in got:
                m = re.match(r"^\S+ task (\d+) ", line)
                to_boss = (m is not None and int(m.group(1)) in ids) or re.match(r"^\S+ worker ", line) is not None
                evlog.write(json.dumps({"t": now_ms(), "line": line, "to_boss": to_boss}) + "\n")
                evlog.flush()
                if to_boss:
                    wake.append(line)
            if wake:
                idle_since = 0
                boss.turn("events", "\n".join(wake), wake)
                continue
            if settled(db, ids):
                if not idle_since:
                    idle_since = now_ms()
                elif now_ms() - idle_since > 3000:
                    stop = "settled: no task queued, running or waiting for its check, and no event line left"
            else:
                idle_since = 0
    except KeyboardInterrupt:
        stop = "interrupted"
    finally:
        events.stop()
        evlog.close()
    run["ended_ms"] = now_ms()
    run["stop"] = stop
    run["boss_turns"] = boss.n
    run["boss_cost_usd"] = boss.cost
    run["session_id"] = boss.session
    with open(os.path.join(out, "tasks.json"), "w") as f:
        json.dump(snapshot(db, a.repo, base, ids, started, out), f, indent=1)
    with open(os.path.join(out, "run.json"), "w") as f:
        json.dump(run, f, indent=1)
    log("stopped: " + stop)
    return 0


if __name__ == "__main__":
    sys.exit(main())
