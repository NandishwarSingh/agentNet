#!/usr/bin/env python3
"""One way of doing a Commit0 library with the installed agentNet: queue it,
wait, put the result together in a fresh copy and grade it. Run it in the
folder where `commit0.py prepare` put the library.
    arms.py <repo> team|apart|solo <workers,comma> [effort]
team:  a project, one piece per part, the workers share the branch
apart: one task per part from the same commit, diffs applied one after another
solo:  one worker does all of it, as a project of one piece
Parts that are held wait for `agentNet landing <id> let-in`."""
import json, os, re, subprocess, sys, time
HERE = os.getcwd()
TOOL = os.path.join(os.path.dirname(os.path.abspath(__file__)), "commit0.py")
NET = "agentNet"

def run(*a, ok=True, cwd=None):
    r = subprocess.run(list(a), capture_output=True, text=True, cwd=cwd)
    if ok and r.returncode: raise SystemExit("%s: %s%s" % (a[:4], r.stdout, r.stderr))
    return r.stdout + (r.stderr if not ok else "")

repo, arm, workers = sys.argv[1], sys.argv[2], sys.argv[3].split(",")
label = arm
if arm == "solo": arm = "team"  # one worker, one piece, without the time limit of a task on its own
effort = sys.argv[4] if len(sys.argv) > 4 else "high"
src = os.path.join(HERE, repo)
setup = run("python3", TOOL, "setup", repo).strip()
n = 1 if arm == "one" else len(workers)
parts = json.loads(run("python3", TOOL, "tasks", repo, src, "--parts", str(n)))["parts"]
pkg = {"marshmallow": "marshmallow", "voluptuous": "voluptuous", "jinja": "jinja2", "imapclient": "imapclient"}[repo]
quick = ".venv/bin/python -m compileall -q %s" % parts[0]["files"][0]["path"].rsplit("/", 1)[0]

def text(p):
    files = "\n".join("- %s (%d unfinished)" % (f["path"], f["stubs"]) for f in p["files"])
    s = ("This is the Python library %s with the bodies of many functions taken out: they hold only their docstring and `pass`. "
         "Write them, so that the library works as its docstrings, its docs and its tests say. Your files:\n%s\n\n" % (repo, files))
    if n > 1: s += "The unfinished functions in other files are being written by somebody else. Don't write those.\n"
    s += "The tests are in the repository; run them with .venv/bin/python -m pytest -q. Don't change tests, and don't look for the library's code anywhere else (pip, the web, other installed copies): write it yourself.\n"
    if arm != "team": s += "First make the environment: %s\n" % setup
    return s

stamp = time.strftime("%m%d-%H%M%S"); t0 = time.time(); ids = []
if arm == "team":
    name = "%s-%s" % (repo[:12], stamp)
    print(run(NET, "project", "new", name, "--repo", src, "--test", quick, "--setup", setup,
              "The library %s complete again: every function whose body was taken out is written, and its test suite passes." % repo))
for i, p in enumerate(parts):
    a = [NET, "task", text(p), "--worker", workers[i], "--effort", effort]
    if arm == "team": a += ["--project", name, "--title", ", ".join(os.path.basename(f["path"]) for f in p["files"])[:80]]
    else: a += ["--repo", src, "--test", setup + " && " + quick]
    out = run(*a); ids.append(re.search(r"(?:task|piece) (\d+)", out).group(1)); print(out.strip())
sys.stdout.flush()
while True:
    r = subprocess.run([NET, "wait", "--all"] + ids, capture_output=True, text=True)
    st = [subprocess.run(["sqlite3", "-readonly", os.path.expanduser("~/.agentnet/agentnet.db"), "select state||'|'||substr(verify,1,60) from tasks where id=" + i], capture_output=True, text=True).stdout.strip() for i in ids]
    if all(s.split("|")[0] in ("done", "failed", "cancelled") and (s.split("|")[1] or not s.startswith("done")) for s in st): break
    print(r.stdout.strip(), st); sys.stdout.flush()
    if "asks" in r.stdout or "needs an answer" in r.stdout or "waits for you" in r.stdout: time.sleep(20)
    time.sleep(3)
took = time.time() - t0
dest = os.path.join(HERE, "out", "%s-%s-%s" % (repo, label, stamp)); os.makedirs(os.path.dirname(dest), exist_ok=True)
run("git", "clone", "-q", src, dest); clash = []
if arm == "team":
    d = [run(NET, "project", name, "diff").rsplit("all of it: ", 1)[1].strip()]
else:
    d = [os.path.expanduser("~/.agentnet/tasks/%s/changes.diff" % i) for i in ids]
for f in d:
    if not os.path.exists(f) or not os.path.getsize(f): clash.append(f + " (nothing)"); continue
    r = subprocess.run(["git", "apply", "--3way", "--whitespace=nowarn", f], cwd=dest, capture_output=True, text=True)
    if r.returncode: clash.append(f + ": " + r.stderr[-300:])
run("/bin/sh", "-c", "cd '%s' && %s" % (dest, setup), ok=False)
g = run("python3", TOOL, "grade", repo, dest, "--timeout", "400", ok=False)
tok = run("sqlite3", "-readonly", os.path.expanduser("~/.agentnet/agentnet.db"), "select sum(tokens_in), sum(tokens_out), count(*) from runs where task_id in (%s)" % ",".join(ids)).strip()
res = {"repo": repo, "arm": label, "workers": workers, "effort": effort, "ids": ids, "states": st, "minutes": round(took / 60, 1), "tokens_in|out|runs": tok, "clashes": clash, "grade": g.strip()[-900:]}
print(json.dumps(res, indent=1)); open(os.path.join(HERE, "results.jsonl"), "a").write(json.dumps(res) + "\n")
