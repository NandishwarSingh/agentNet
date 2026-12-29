#!/usr/bin/env python3
"""How often does a worker's result fit a change that landed under it?

A real worker reads a module, waits, and writes code that uses it. While it
waits, or in the moment before it writes, a stand-in teammate lands a change
to that module: another name, another order of arguments or another unit. The
result is right only if it fits the module as it is now. One run is several
such steps in one conversation.

    python3 tools/bench/planted.py <worker> [--kind claude] [--runs 4]

<worker> is a worker of the installed agentNet that nothing else uses
meanwhile: its sandbox and login are borrowed, in a state folder of the
bench's own. On separate copies none of these can come out right, as the
worker has no way to know."""
import argparse
import json
import os
import sqlite3
import subprocess
import sys
import time

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "tests", "team"))
from net import Net, say, shell, wait_for, write  # noqa: E402

# before, after, how it's told, a check of the result
STEPS = [
    ("price", "def format_price(cents):\n    return '%.2f' % (cents / 100)\n",
     "def show_price(cents):\n    return '%.2f' % (cents / 100)\n",
     "format_price is called show_price now", "prints the price 1250 cents", "12.50"),
    ("area", "def area(width, height):\n    return width * 1000 + height\n",
     "def area(height, width):\n    return width * 1000 + height\n",
     "area takes the height first now", "prints the area for width 3 and height 7", "3007"),
    ("clock", "def wait_text(seconds):\n    return '%d min' % (seconds // 60)\n",
     "def wait_text(minutes):\n    return '%d min' % minutes\n",
     "wait_text takes minutes now, not seconds", "prints the waiting text for five minutes", "5 min"),
    ("names", "def full_name(first, last):\n    return first + ' ' + last\n",
     "def full_name(person):\n    return person['first'] + ' ' + person['last']\n",
     "full_name takes one dictionary with first and last now", "prints the full name of Ada Lovelace", "Ada Lovelace"),
    ("tax", "RATE = 20\n\n\ndef with_tax(amount):\n    return amount * (100 + RATE) // 100\n",
     "def with_tax(amount, rate):\n    return amount * (100 + rate) // 100\n",
     "with_tax needs the rate as its second argument now, RATE is gone", "prints 200 with a tax of 20 percent added", "240"),
]


def one_run(real, kind, n):
    db = sqlite3.connect(os.path.expanduser("~/.agentnet/agentnet.db"))
    sandbox, model, effort = db.execute("SELECT sandbox, model, effort FROM workers WHERE name = ?", (real,)).fetchone()
    db.close()
    files = {"%s.py" % s[0]: s[1] for s in STEPS}
    files["wait.sh"] = 'touch "$HOME/at-$1"; i=0; while [ ! -f "$HOME/go-$1" ] && [ $i -lt 300 ]; do sleep 0.2; i=$((i+1)); done; echo ready\n'
    net = Net(["mate"], files=files)
    for name in [f for f in os.listdir(sandbox) if f.startswith(("at-", "go-"))]:
        os.remove(os.path.join(sandbox, name))
    results = []
    try:
        net.cli("add", "real", "--no-login", *(["--kind", "claude"] if kind == "claude" else []))
        net.sql("UPDATE workers SET state = 'ready', sandbox = ?, model = ?, effort = ? WHERE name = 'real'", sandbox, model, effort)
        net.project("--test", "true", goal="five small programs, each using one of the modules")
        steps = []
        for i, s in enumerate(STEPS):
            steps += [wait_for("land-%d" % i, 600), write(s[0] + ".py", s[2]), shell("agentNet land '%s'" % s[3])]
        net.script("mate", "mate", *steps, say("done"))
        text = "Do these steps in order, one at a time:\n"
        for i, s in enumerate(STEPS):
            text += ("%d. Read %s.py. Then run: sh wait.sh %d (it can take a minute). Then write use_%s.py, a program that %s, using the function in %s.py. Don't run it.\n"
                     % (i + 1, s[0], i, s[0], s[4], s[0]))
        real_id = net.cli("task", text, "--project", "shop", "--worker", "real", "--title", "The programs", *(["--effort", "low"] if kind != "claude" else []))
        real_id = int(real_id.split("queued piece ")[1].split()[0])
        net.piece("mate", "--worker", "mate", "--title", "The modules")
        net.up()
        for i in range(len(STEPS)):
            end = time.time() + 240
            while not os.path.exists(os.path.join(sandbox, "at-%d" % i)):
                if time.time() > end or net.state(real_id) not in ("queued", "running"):
                    raise RuntimeError("step %d never came: %s\n%s" % (i, net.state(real_id), net.log()[-1500:]))
                time.sleep(0.1)
            # every other change lands only once the worker is on its way to write
            late = (i + n) % 2 == 1
            if late:
                open(os.path.join(sandbox, "go-%d" % i), "w").close()
            net.signal("mate", "land-%d" % i)
            net.wait("change %d to land" % i, lambda: net.one("SELECT count(*) FROM landings WHERE state = 'landed' AND worker = 'mate'") > i, 60)
            if not late:
                open(os.path.join(sandbox, "go-%d" % i), "w").close()
            results.append({"step": STEPS[i][0], "late": late})
        net.finished(real_id, seconds=240)
        log = open(os.path.join(net.home, "tasks", str(real_id), "events.ndjson")).read()
        for i, s in enumerate(STEPS):
            check = os.path.join(net.root, "check")
            os.makedirs(check, exist_ok=True)
            for name in (s[0] + ".py", "use_" + s[0] + ".py"):
                try:
                    body = net.team("show", "team:" + name)
                except AssertionError:
                    body = ""
                open(os.path.join(check, name), "w").write(body + "\n")
            r = subprocess.run([sys.executable, "-I", "-c", "import sys; sys.path.insert(0, '.'); exec(open('use_%s.py').read())" % s[0]],
                               cwd=check, capture_output=True, text=True, timeout=10)
            results[i]["right"] = s[5] in r.stdout
            results[i]["printed"] = (r.stdout + r.stderr).strip()[-120:]
        extra = {"refused_writes": log.count("Nothing was written."), "told": log.count("changed under you"), "verdict": net.verdict(real_id)[:80]}
    finally:
        net.close()
        for name in [f for f in os.listdir(sandbox) if f.startswith(("at-", "go-"))]:
            os.remove(os.path.join(sandbox, name))
    return {"worker": kind, "model": model, "steps": results, **extra}


def main():
    p = argparse.ArgumentParser()
    p.add_argument("worker")
    p.add_argument("--kind", default="command-code")
    p.add_argument("--runs", type=int, default=4)
    p.add_argument("--first", type=int, default=0)
    p.add_argument("--out", default="")
    a = p.parse_args()
    right = total = 0
    for n in range(a.first, a.first + a.runs):
        t0 = time.time()
        r = one_run(a.worker, a.kind, n)
        r["seconds"] = round(time.time() - t0)
        right += sum(s["right"] for s in r["steps"])
        total += len(r["steps"])
        print(json.dumps(r), flush=True)
        if a.out:
            with open(a.out, "a") as f:
                f.write(json.dumps(r) + "\n")
    print("%d of %d fit the change" % (right, total))


if __name__ == "__main__":
    main()
