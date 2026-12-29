#!/usr/bin/env python3
"""The benchmark's numbers from a results folder, next to the old setup's.

    python3 tools/bench/report.py <results folder>

Prints the phase D gate's three numbers with the baseline from PLAN.md, and
writes the same as a BENCHMARKS.md section to <results folder>/report.md.
Python 3 standard library only.
"""

import json
import os
import statistics
import sys
import time

CHECK_KINDS = ("verified", "verify-failed", "verify-skipped", "verify-unsure")
INF = float("inf")

# PLAN.md, "Why rebuild": the old setup's busiest day, 2026-12-21.
BASE_TOKENS = 1_640_000_000
BASE_TASKS = 81
BASE_CHECKINS = 316
BASE_VERDICT_MIN = (6, 17, 36)
GATE_TOKENS = 10_000_000
GATE_VERDICT_S = 300

ACTION_TOOLS = ("mcp__agentNet__task_result", "mcp__agentNet__task_answer", "mcp__agentNet__task_cancel")
POLL_TOOLS = ("mcp__agentNet__task_status", "mcp__agentNet__task_list", "mcp__agentNet__worker_list")


def load(folder):
    with open(os.path.join(folder, "run.json")) as f:
        run = json.load(f)
    with open(os.path.join(folder, "tasks.json")) as f:
        tasks = json.load(f)
    turns = []
    with open(os.path.join(folder, "turns.jsonl")) as f:
        for line in f:
            if line.strip():
                turns.append(json.loads(line))
    return run, tasks, turns


def decisions(task):
    """The boss's decisions on a task, as (at ms, what, slack ms). Commit
    times have whole seconds, so a merge may show up to 999 ms early."""
    out = []
    for e in task["events"]:
        if e["kind"] == "queued" and e["detail"].startswith("answered by the boss"):
            out.append((e["at"], "sent back", 0))
        elif e["kind"] == "cancelled":
            out.append((e["at"], "cancelled", 0))
    if task["merged"] and task["merged_at"]:
        out.append((task["merged_at"], "applied", 999))
    return sorted(out)


def verdicts(task):
    """One entry per check event: when it happened, the worker's done
    before it, and the boss's first decision after it (if any)."""
    checks = [e for e in task["events"] if e["kind"] in CHECK_KINDS]
    dones = [e["at"] for e in task["events"] if e["kind"] == "done"]
    ds = decisions(task)
    out = []
    for i, e in enumerate(checks):
        end = checks[i + 1]["at"] if i + 1 < len(checks) else INF
        found = None
        for at, what, slack in ds:
            if e["at"] - slack <= at < end:
                found = (at, what)
                break
        done = max([d for d in dones if d <= e["at"]], default=0)
        v = {"task": task["id"], "bench_id": task["bench_id"], "check": e["kind"], "check_at": e["at"],
             "done_at": done, "verdict": found[1] if found else "", "verdict_at": found[0] if found else 0}
        v["seconds"] = max(0.0, (found[0] - e["at"]) / 1000) if found else INF
        v["from_done_s"] = max(0.0, (found[0] - done) / 1000) if found and done else INF
        out.append(v)
    return out


def median(xs):
    return statistics.median(xs) if xs else INF


def fmt_s(s):
    if s == INF:
        return "none"
    if s < 120:
        return "%.0f s" % s
    return "%.1f min" % (s / 60)


def tool_name(t):
    return t.get("name", "")


def is_action(t):
    if tool_name(t) in ACTION_TOOLS:
        return True
    cmd = t.get("input", {}).get("command", "") if tool_name(t) == "Bash" else ""
    return "git apply" in cmd or "git commit" in cmd


def numbers(run, tasks, turns):
    n = {}
    tok = sum(t["input"]["total"] for t in turns)
    n["tokens"] = tok
    n["tokens_uncached"] = sum(t["input"]["uncached"] for t in turns)
    n["tokens_cache_read"] = sum(t["input"]["cache_read"] for t in turns)
    n["tokens_cache_write"] = sum(t["input"]["cache_write"] for t in turns)
    n["tokens_out"] = sum(t["input"]["output"] for t in turns)
    n["cost"] = sum(t.get("cost_usd") or 0 for t in turns)
    n["api_calls"] = sum(t.get("api_calls") or 0 for t in turns)
    n["stream_tokens"] = sum(t.get("stream_input") or 0 for t in turns)
    # merged batch tasks: a task the boss queued twice and applied twice counts once
    n["merged"] = len({t["bench_id"] if t["bench_id"] != "?" else t["id"] for t in tasks["tasks"] if t["merged"]})
    n["queued"] = len(tasks["tasks"])
    n["asked"] = run.get("tasks_asked", n["queued"])
    n["per_merged"] = tok / n["merged"] if n["merged"] else INF
    n["turns"] = len(turns)
    n["plan_turns"] = sum(1 for t in turns if t["trigger"] == "plan")
    n["event_turns"] = sum(1 for t in turns if t["trigger"] == "events")
    n["other_turns"] = n["turns"] - n["plan_turns"] - n["event_turns"]
    n["event_lines"] = sum(len(t["lines"]) for t in turns)
    n["idle_event_turns"] = sum(1 for t in turns if t["trigger"] == "events" and not any(is_action(x) for x in t["tools"]))
    n["polls"] = sum(1 for t in turns for x in t["tools"] if tool_name(x) in POLL_TOOLS)
    n["denials"] = [d for t in turns for d in (t.get("permission_denials") or [])]
    n["failed_turns"] = [t["n"] for t in turns if t.get("subtype") != "success"]
    vs = [v for t in tasks["tasks"] for v in verdicts(t)]
    n["verdicts"] = vs
    n["median_s"] = median([v["seconds"] for v in vs])
    n["median_from_done_s"] = median([v["from_done_s"] for v in vs])
    n["undecided"] = sum(1 for v in vs if not v["verdict"])
    checks = [(v["check_at"] - v["done_at"]) / 1000 for v in vs if v["done_at"]]
    n["median_check_s"] = median(checks)
    n["worker_tokens"] = sum(r["tokens_in"] for t in tasks["tasks"] for r in t["runs"])
    n["worker_runs"] = sum(len(t["runs"]) for t in tasks["tasks"])
    n["wall_s"] = (run["ended_ms"] - run["started_ms"]) / 1000
    models = set()
    for t in turns:
        models.update((t.get("model_usage") or {}).keys())
    n["models"] = sorted(models)
    versions = {t.get("claude_code_version") for t in turns if t.get("claude_code_version")}
    n["cc_version"] = ", ".join(sorted(versions)) or run.get("claude_version", "")
    return n


def plural(k, one, many):
    return "%d %s" % (k, one if k == 1 else many)


def met(ok):
    return "met" if ok else "NOT met"


def render(run, tasks, n):
    base_per_task = BASE_TOKENS / BASE_TASKS
    date = time.strftime("%Y-%m-%d", time.gmtime(run["started_ms"] / 1000))
    dry = run.get("dry_run")
    lines = []
    if dry:
        lines.append("### Dry run, %s: %d tasks, fake workers (not a result)" % (date, n["asked"]))
        lines.append("")
        boss = ("The boss was a stand-in script, so its token numbers are made up too."
                if "stand-in" in run.get("claude_version", "") else
                "The token numbers come from a real Claude Code boss on %s." % ", ".join(n["models"] or ["?"]))
        lines.append("Fake workers copied in reference solutions, so this checks the harness and "
                     "its arithmetic, not agentNet's workers or a real boss's review. " + boss)
    else:
        lines.append("### %s: %d tasks" % (date, n["asked"]))
        lines.append("")
        lines.append("Boss: Claude Code on %s." % ", ".join(n["models"] or ["?"]))
    lines.append("")
    lines.append("%s, Claude Code %s, boss config %s, base %s. Run stopped: %s." % (
        run.get("agentnet_version", "agentNet"), n["cc_version"], run.get("boss_config"),
        run.get("base", "")[:12], run.get("stop") or "?"))
    lines.append("")
    per = "none merged" if n["merged"] == 0 else "{:,.0f}".format(n["per_merged"])
    lines.append("| | This run | Old setup, 2026-12-21 | Gate |")
    lines.append("|---|---|---|---|")
    lines.append("| Boss input tokens per merged task | %s (%s over %d of %d merged) | about %d million (1.64 billion over %d delivered) | 10 million or less |" % (
        per, "{:,}".format(n["tokens"]), n["merged"], n["asked"], round(base_per_task / 1e6), BASE_TASKS))
    lines.append("| Check-ins that found nothing | %d | %d timed check-ins, most found nothing | 0 |" % (
        n["other_turns"], BASE_CHECKINS))
    lines.append("| Median time from check to verdict | %s (%d checks, %d without a verdict) | %s min, per worker | under 5 min |" % (
        fmt_s(n["median_s"]), len(n["verdicts"]), n["undecided"], ", ".join(str(m) for m in BASE_VERDICT_MIN)))
    lines.append("")
    if dry:
        lines.append("A dry run says nothing about the gate: the workers were fake.")
    else:
        lines.append("Against the gate: tokens per merged task %s, check-ins %s, time to verdict %s." % (
            met(n["per_merged"] <= GATE_TOKENS), met(n["other_turns"] == 0), met(n["median_s"] < GATE_VERDICT_S)))
    lines.append("")
    lines.append("Details:")
    lines.append("")
    lines.append("- Boss input %s: %s uncached, %s cache reads, %s cache writes; %s output tokens; %s in %s; $%.4f at list price." % (
        "{:,}".format(n["tokens"]), "{:,}".format(n["tokens_uncached"]), "{:,}".format(n["tokens_cache_read"]),
        "{:,}".format(n["tokens_cache_write"]), "{:,}".format(n["tokens_out"]), plural(n["api_calls"], "API call", "API calls"),
        plural(n["turns"], "boss turn", "boss turns"), n["cost"]))
    if n["queued"] != n["asked"]:
        lines.append("- The boss queued %d tasks for the %d in the batch." % (n["queued"], n["asked"]))
    lines.append("- Turns: %d to plan the batch, %d woken by %d event lines, %d by anything else. %d event turns ended without reading, applying or answering anything; %d status or list calls in all." % (
        n["plan_turns"], n["event_turns"], n["event_lines"], n["other_turns"], n["idle_event_turns"], n["polls"]))
    lines.append("- From the worker's done to the verdict, which includes agentNet's own check: median %s. The check itself took a median %s." % (
        fmt_s(n["median_from_done_s"]), "none" if n["median_check_s"] == INF else "%.1f s" % n["median_check_s"]))
    lines.append("- Workers: %d runs, %s input tokens. Whole batch: %s." % (
        n["worker_runs"], "{:,}".format(n["worker_tokens"]), fmt_s(n["wall_s"])))
    if n["stream_tokens"] != n["tokens"]:
        lines.append("- The boss's own API calls in the stream add up to %s input tokens; the rest of the %s came from Claude Code's side calls." % (
            "{:,}".format(n["stream_tokens"]), "{:,}".format(n["tokens"])))
    if n["denials"]:
        names = sorted({d.get("tool_name", "?") for d in n["denials"]})
        lines.append("- %s denied: %s." % (plural(len(n["denials"]), "tool call was", "tool calls were"), ", ".join(names)))
    if n["failed_turns"]:
        lines.append("- Turns that didn't end cleanly: %s." % ", ".join(str(x) for x in n["failed_turns"]))
    lines.append("")
    lines.append("Each check and its verdict:")
    lines.append("")
    for v in n["verdicts"]:
        what = {"verified": "passed its check", "verify-failed": "failed its check",
                "verify-skipped": "done but not checked (no test command)",
                "verify-unsure": "couldn't be checked (the sandbox refuses what the test needs)"}[v["check"]]
        if v["verdict"]:
            lines.append("- %s (task %d): %s, %s after %s" % (v["bench_id"], v["task"], what, v["verdict"], fmt_s(v["seconds"])))
        else:
            lines.append("- %s (task %d): %s, no verdict" % (v["bench_id"], v["task"], what))
    for t in tasks["tasks"]:
        if not any(e["kind"] in CHECK_KINDS for e in t["events"]):
            lines.append("- %s (task %d): never checked, ended %s" % (t["bench_id"], t["id"], t["state"]))
    return "\n".join(lines) + "\n"


def main():
    if len(sys.argv) != 2:
        sys.stderr.write("usage: report.py <results folder>\n")
        return 2
    folder = sys.argv[1]
    run, tasks, turns = load(folder)
    n = numbers(run, tasks, turns)
    text = render(run, tasks, n)
    with open(os.path.join(folder, "report.md"), "w") as f:
        f.write(text)
    sys.stdout.write(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
