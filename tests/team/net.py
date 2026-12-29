"""A whole agentNet for a test: its own state folder, workers that are
stand-ins (tests/fixtures/team/fake-agent), a small repository, and the real
service, sandbox, hooks and checks."""
import json
import os
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
AGENTNET = os.path.join(ROOT, "build", "agentNet")
FAKE = os.path.join(ROOT, "tests", "fixtures", "team", "fake-agent")

HELPER = "def format_price(a):\n    return a\n\n\ndef spare():\n    return 0\n"
CHECK = "import helper\nassert helper.format_price(3) is not None\n"


def git(folder, *args):
    env = {"PATH": os.environ["PATH"], "HOME": "/var/empty", "GIT_CONFIG_GLOBAL": "/dev/null",
           "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@localhost",
           "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@localhost"}
    r = subprocess.run(["git", "-C", folder] + list(args), env=env, capture_output=True, text=True)
    if r.returncode != 0:
        raise AssertionError("git %s: %s" % (" ".join(args), r.stderr))
    return r.stdout.strip()


class Net:
    def __init__(self, workers, files=None, claude=(), **env):
        self.root = os.path.realpath(tempfile.mkdtemp(prefix="agentnet-team."))
        self.home = os.path.join(self.root, "state")
        self.repo = os.path.join(self.root, "repo")
        self.env = dict(os.environ, AGENTNET_HOME=self.home, AGENTNET_HOME_PROGRAMS="1", AGENTNET_AUTOSTART="0", **env)
        self.boxes = {}
        for name in workers:
            self.cli("add", name, "--no-login")
            box = os.path.join(self.home, "boxes", name)
            self.boxes[name] = box
            os.makedirs(os.path.join(box, "scripts"))
            shutil.copy(FAKE, os.path.join(box, ".local", "bin", "command-code"))
        for name in claude:
            # Claude Code is found on the owner's PATH, not in the worker's home
            tools = os.path.join(self.root, "tools")
            os.makedirs(tools, exist_ok=True)
            shutil.copy(FAKE, os.path.join(tools, "claude"))
            self.env["PATH"] = tools + ":" + self.env["PATH"]
            self.cli("add", name, "--kind", "claude", "--no-login")
            self.boxes[name] = os.path.join(self.home, "boxes", name)
            os.makedirs(os.path.join(self.boxes[name], "scripts"))
        self.sql("UPDATE workers SET state = 'ready'")
        os.makedirs(self.repo)
        git(self.repo, "init", "-q", "-b", "main")
        for path, text in (files or {"helper.py": HELPER, "check.py": CHECK}).items():
            full = os.path.join(self.repo, path)
            os.makedirs(os.path.dirname(full), exist_ok=True)
            with open(full, "w") as f:
                f.write(text)
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-q", "-m", "start")

    def close(self):
        subprocess.run([AGENTNET, "down"], env=self.env, capture_output=True)
        if os.environ.get("KEEP"):
            print("kept", self.root, file=sys.stderr)
        else:
            shutil.rmtree(self.root, ignore_errors=True)

    def cli(self, *args, ok=True):
        r = subprocess.run([AGENTNET] + [str(a) for a in args], env=self.env, capture_output=True, text=True, timeout=30)
        if ok and r.returncode != 0:
            raise AssertionError("agentNet %s: exit %d: %s%s" % (" ".join(map(str, args)), r.returncode, r.stdout, r.stderr))
        return (r.stdout + r.stderr).strip()

    def up(self):
        self.cli("up", "--no-boss")

    def sql(self, text, *args):
        db = sqlite3.connect(os.path.join(self.home, "agentnet.db"), timeout=10)
        try:
            with db:
                return db.execute(text, args).fetchall()
        finally:
            db.close()

    def one(self, text, *args):
        rows = self.sql(text, *args)
        return rows[0][0] if rows else None

    def script(self, worker, name, *steps):
        with open(os.path.join(self.boxes[worker], "scripts", name + ".jsonl"), "w") as f:
            f.write("".join(json.dumps(s) + "\n" for s in steps))

    def seen(self, worker, event=None):
        """What the stand-in recorded: hooks' answers, what tools printed."""
        path = os.path.join(self.boxes[worker], "seen.jsonl")
        if not os.path.exists(path):
            return []
        with open(path) as f:
            rows = [json.loads(line) for line in f if line.strip()]
        return [r for r in rows if event is None or r["event"] == event]

    def prompt(self, worker, name, n=1):
        with open(os.path.join(self.boxes[worker], "runs", "%s.%d.prompt" % (name, n))) as f:
            return f.read()

    def signal(self, worker, name):
        """Lets a stand-in past {"wait_file": name}."""
        open(os.path.join(self.boxes[worker], name), "w").close()

    def reached(self, worker, name):
        return os.path.exists(os.path.join(self.boxes[worker], name))

    def tool(self, tool_name, **args):
        """One call of an MCP tool: its text, and whether it's an error."""
        lines = [{"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {
                      "protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "t", "version": "0"}}},
                 {"jsonrpc": "2.0", "method": "notifications/initialized"},
                 {"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": tool_name, "arguments": args}}]
        r = subprocess.run([AGENTNET, "mcp"], input="".join(json.dumps(x) + "\n" for x in lines), env=self.env,
                           capture_output=True, text=True, timeout=30)
        answer = json.loads(r.stdout.strip().split("\n")[-1])
        return answer["result"]["content"][0]["text"], answer["result"]["isError"]

    def project(self, *options, name="shop", goal="a shop that works"):
        return self.cli("project", "new", name, "--repo", self.repo, *options, goal)

    def piece(self, script, *options, project="shop"):
        out = self.cli("task", "script:" + script, "--project", project, *options)
        return int(out.split("queued piece ")[1].split()[0])

    def state(self, task):
        return self.one("SELECT state FROM tasks WHERE id = ?", task)

    def verdict(self, task):
        return self.one("SELECT verify FROM tasks WHERE id = ?", task) or ""

    def team(self, *args, project=1):
        return git(os.path.join(self.home, "projects", str(project), "team.git"), *args)

    def log(self):
        with open(os.path.join(self.home, "service.log")) as f:
            return f.read()

    def wait(self, what, test, seconds=40):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            if test():
                return
            time.sleep(0.1)
        rows = self.sql("SELECT id, state, substr(verify, 1, 300), result FROM tasks")
        lands = self.sql("SELECT id, task_id, state, what, detail FROM landings")
        raise AssertionError("waited %d s for %s\ntasks: %s\nlandings: %s\nlog:\n%s" % (seconds, what, rows, lands, self.log()[-3000:]))

    def finished(self, *tasks, seconds=60):
        for task in tasks:
            self.wait("task %d to be over" % task, lambda: self.verdict(task) != "" or self.state(task) in ("failed", "cancelled"), seconds)


LAND = "agentNet land "


def read(path):
    return {"tool": "read", "path": path}


def write(path, content, **more):
    return dict({"tool": "write", "path": path, "content": content}, **more)


def edit(path, old, new, **more):
    return dict({"tool": "edit", "path": path, "old": old, "new": new}, **more)


def shell(command):
    return {"tool": "shell", "command": command}


def wait_for(name, seconds=30):
    return {"wait_file": name, "seconds": seconds}


def touch(name):
    return {"touch": name}


def say(text):
    return {"say": text}
