#!/usr/bin/env python3
"""Prepare and grade repositories from the public Commit0 benchmark.

    python3 tools/bench/commit0.py prepare <name> <folder>
    python3 tools/bench/commit0.py setup <name>
    python3 tools/bench/commit0.py tasks <name> <folder> --parts N
    python3 tools/bench/commit0.py grade <name> <folder> [--timeout S]
    python3 tools/bench/commit0.py expected <name>

Standard library only, Python 3.9 or newer.
"""

import argparse
import ast
import json
import os
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ET

REPOS = {
    "marshmallow": {
        "base": "bd290d2b49",
        "source": "src/marshmallow",
        "tests": "tests",
        # pip install -e .[dev]
        "install": [["-e", ".[dev]"]],
    },
    "imapclient": {
        "base": "7ca5a23640",
        "source": "imapclient",
        "tests": "tests",
        # pip install -e . then requirements-dev.txt
        "install": [["-e", "."], ["-r", "requirements-dev.txt"]],
    },
    "jinja": {
        "base": "264454b514",
        "source": "src/jinja2",
        "tests": "tests",
        # pip install -e . then requirements/dev.txt and requirements/tests.txt
        "install": [["-e", "."], ["-r", "requirements/dev.txt"],
                    ["-r", "requirements/tests.txt"]],
    },
    "voluptuous": {
        "base": "d98e0a0b6a",
        "source": "voluptuous",
        "tests": "voluptuous/tests",
        # pip install -e .
        "install": [["-e", "."]],
    },
}

# Number of reference tests that pass, counted with Python 3.10.20 in a fresh
# virtual environment on 2026-12-29. None means not run.
EXPECTED = {
    "marshmallow": 1229,
    "imapclient": 267,
    "jinja": 841,
    "voluptuous": 149,
}

DEFAULT_UPSTREAM = "https://github.com/commit-0"
TEST_TIMEOUT = "20"
GRADE_TIMEOUT = 900.0


class BenchError(Exception):
    """A clear, user-facing failure."""


def repo_spec(name):
    if name not in REPOS:
        raise BenchError("unknown repository %r (use one of %s)" %
                         (name, ", ".join(sorted(REPOS))))
    return REPOS[name]


def upstream_url(name):
    """The repository URL, or a local path when COMMIT0_REPO_BASE points at
    a folder of repositories (used by the tests so they need no network)."""
    base = os.environ.get("COMMIT0_REPO_BASE", DEFAULT_UPSTREAM)
    if base.startswith("file://") or os.path.isabs(base) or base.startswith("."):
        return os.path.join(base, name)
    return base.rstrip("/") + "/" + name


def git(folder, *args, env=None):
    return subprocess.run(["git", "-C", folder] + list(args),
                          capture_output=True, text=True, env=env)


def run_checked(cmd, cwd=None, env=None, what=""):
    r = subprocess.run(cmd, cwd=cwd, env=env, capture_output=True, text=True)
    if r.returncode != 0:
        detail = (r.stderr or r.stdout or "").strip()
        raise BenchError("%s failed: %s" % (what or " ".join(cmd), detail))
    return r


def venv_ignored(folder):
    path = os.path.join(folder, ".gitignore")
    if not os.path.exists(path):
        return False
    with open(path, encoding="utf-8", errors="replace") as f:
        lines = [line.strip() for line in f]
    covered = (".venv/", ".venv", "/.venv/", "/.venv", "**/.venv/", "**/.venv",
               ".venv/*", "/.venv/*", ".venv*", "/.venv*")
    return any(line in covered for line in lines)


def add_venv_ignore(folder):
    """Add `.venv/` to .gitignore unless an existing line covers it."""
    if venv_ignored(folder):
        return False
    path = os.path.join(folder, ".gitignore")
    old = ""
    if os.path.exists(path):
        with open(path, encoding="utf-8", errors="replace") as f:
            old = f.read()
    if old and not old.endswith("\n"):
        old += "\n"
    with open(path, "w", encoding="utf-8") as f:
        f.write(old + ".venv/\n")
    return True


def prepare(name, folder):
    spec = repo_spec(name)
    folder = os.path.abspath(folder)
    if os.path.exists(folder):
        if not os.path.isdir(folder):
            raise BenchError("%s exists and is not a folder" % folder)
        if os.listdir(folder):
            raise BenchError("%s exists and is not empty" % folder)

    url = upstream_url(name)
    with tempfile.TemporaryDirectory(prefix="commit0-") as tmp:
        clone = os.path.join(tmp, "clone")
        run_checked(["git", "clone", "--quiet", "--depth", "1", "--branch",
                     "commit0_combined", "--single-branch", url, clone],
                    what="cloning %s" % url)
        r = run_checked(["git", "-C", clone, "rev-parse", "HEAD"],
                        what="reading cloned commit")
        commit = r.stdout.strip()
        if not commit.startswith(spec["base"]):
            raise BenchError("cloned commit %s does not start with expected base %s"
                             % (commit[:12], spec["base"]))
        copy_tree_without_git(clone, folder)

    add_venv_ignore(folder)
    env = dict(os.environ, GIT_AUTHOR_NAME="bench", GIT_AUTHOR_EMAIL="bench@example.invalid",
               GIT_COMMITTER_NAME="bench", GIT_COMMITTER_EMAIL="bench@example.invalid")
    run_checked(["git", "init", "--quiet"], cwd=folder, env=env, what="git init")
    run_checked(["git", "-C", folder, "config", "user.name", "bench"], env=env,
                what="setting git user name")
    run_checked(["git", "-C", folder, "config", "user.email", "bench@example.invalid"],
                env=env, what="setting git user email")
    run_checked(["git", "-C", folder, "add", "-A"], env=env, what="staging base files")
    run_checked(["git", "-C", folder, "commit", "--quiet", "--no-gpg-sign",
                 "-m", "commit0 base"], env=env, what="committing base files")
    return folder


def copy_tree_without_git(source, target):
    os.makedirs(target, exist_ok=True)
    for entry in sorted(os.listdir(source)):
        if entry == ".git":
            continue
        src = os.path.join(source, entry)
        dst = os.path.join(target, entry)
        if os.path.isdir(src) and not os.path.islink(src):
            shutil.copytree(src, dst, symlinks=True)
        else:
            shutil.copy2(src, dst, follow_symlinks=False)


def setup_command(name, use_uv=None):
    spec = repo_spec(name)
    if use_uv is None:
        use_uv = shutil.which("uv") is not None
    cmds = []
    if use_uv:
        cmds.append("uv venv --python 3.10 .venv")
        pipecmd = "uv pip install --python .venv/bin/python"
    else:
        cmds.append("python3 -m venv .venv")
        pipecmd = ".venv/bin/pip install"
    for args in spec["install"]:
        cmds.append(pipecmd + " " + " ".join(shlex.quote(a) for a in args))
    cmds.append(pipecmd + " pytest pytest-timeout")
    return " && ".join(cmds)


def is_stub_function(node):
    body = node.body
    if not body:
        return False
    i = 0
    first = body[0]
    if (isinstance(first, ast.Expr) and isinstance(first.value, ast.Constant)
            and isinstance(first.value.value, str)):
        i = 1
    rest = body[i:]
    return len(rest) == 1 and isinstance(rest[0], ast.Pass)


def count_stubs(tree):
    n = 0
    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            if is_stub_function(node):
                n += 1
    return n


def module_key(rel_from_source, package):
    parts = rel_from_source[:-3].split("/")
    if parts and parts[-1] == "__init__":
        parts = parts[:-1]
    return ".".join([package] + parts)


def module_edges(tree, key, is_init, known):
    """Files in `known` that this module imports."""
    targets = set()
    current = key.split(".")
    if is_init:
        pkg = current
    else:
        pkg = current[:-1]

    def add_name(name):
        if not name:
            return
        if name in known:
            targets.add(known[name])
        else:
            # A name may itself be a package prefix of a module.
            parts = name.split(".")
            for i in range(len(parts), 0, -1):
                prefix = ".".join(parts[:i])
                if prefix in known:
                    targets.add(known[prefix])
                    break

    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            for alias in node.names:
                add_name(alias.name)
        elif isinstance(node, ast.ImportFrom):
            if node.level == 0:
                base = node.module or ""
                add_name(base)
                for alias in node.names:
                    if alias.name != "*":
                        add_name(base + "." + alias.name if base else alias.name)
            else:
                up = node.level - 1
                if up > len(pkg):
                    continue
                base_parts = pkg[:len(pkg) - up] if up else list(pkg)
                base = ".".join(base_parts)
                if node.module:
                    base = base + "." + node.module if base else node.module
                add_name(base)
                for alias in node.names:
                    if alias.name != "*":
                        add_name(base + "." + alias.name if base else alias.name)
    return targets


def source_files(folder, source_rel):
    """Map repo-relative path -> (tree, stubs) for .py files with stubs."""
    root = os.path.join(folder, source_rel)
    if not os.path.isdir(root):
        raise BenchError("source folder %s does not exist in %s" % (source_rel, folder))
    out = {}
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames.sort()
        for filename in sorted(filenames):
            if not filename.endswith(".py"):
                continue
            full = os.path.join(dirpath, filename)
            rel_repo = os.path.relpath(full, folder).replace(os.sep, "/")
            rel_src = os.path.relpath(full, root).replace(os.sep, "/")
            with open(full, encoding="utf-8", errors="replace") as f:
                text = f.read()
            try:
                tree = ast.parse(text, filename=rel_repo)
            except SyntaxError as exc:
                raise BenchError("cannot parse %s: %s" % (rel_repo, exc))
            stubs = count_stubs(tree)
            if stubs:
                out[rel_repo] = (rel_src, tree, stubs)
    return out


def import_graph(files, package):
    """Undirected adjacency between stub-bearing files that import each other."""
    known = {}
    meta = {}
    for rel_repo, (rel_src, tree, _stubs) in files.items():
        key = module_key(rel_src, package)
        known[key] = rel_repo
        meta[rel_repo] = (key, rel_src.split("/")[-1] == "__init__.py", tree)
    adj = {rel: set() for rel in files}
    for rel_repo, (key, is_init, tree) in meta.items():
        for target in module_edges(tree, key, is_init, known):
            if target != rel_repo:
                adj[rel_repo].add(target)
                adj[target].add(rel_repo)
    return adj


def connected_components(files, adj):
    seen = set()
    comps = []
    for rel in sorted(files):
        if rel in seen:
            continue
        stack = [rel]
        seen.add(rel)
        comp = []
        while stack:
            cur = stack.pop()
            comp.append(cur)
            for nb in sorted(adj.get(cur, ())):
                if nb not in seen:
                    seen.add(nb)
                    stack.append(nb)
        comps.append(sorted(comp))
    return comps


def split_parts(files, adj, nparts):
    """Greedy split into `nparts` parts.

    Files that import each other form connected components. Components whose
    stub count fits under 1.5 times the average part size stay whole and go to
    the least-loaded part that still fits; larger components are split file by
    file, each going to the least-loaded part that stays under the limit (or
    else the least-loaded part). Ties always go to the lowest part number, and
    all lists are sorted, so the result is stable.
    """
    stubs = {rel: info[2] for rel, info in files.items()}
    total = sum(stubs.values())
    avg = float(total) / nparts
    limit = 1.5 * avg
    bins = [{"files": [], "stubs": 0} for _ in range(nparts)]

    def pick(weight):
        fits = [i for i, b in enumerate(bins) if b["stubs"] + weight <= limit]
        if fits:
            return min(fits, key=lambda i: (bins[i]["stubs"], i))
        return min(range(nparts), key=lambda i: (bins[i]["stubs"], i))

    comps = connected_components(files, adj)
    comps.sort(key=lambda c: (-sum(stubs[x] for x in c), c[0]))
    for comp in comps:
        size = sum(stubs[x] for x in comp)
        if size <= limit:
            i = pick(size)
            bins[i]["files"].extend(comp)
            bins[i]["stubs"] += size
        else:
            for rel in sorted(comp, key=lambda x: (-stubs[x], x)):
                i = pick(stubs[rel])
                bins[i]["files"].append(rel)
                bins[i]["stubs"] += stubs[rel]

    parts = []
    for i, b in enumerate(bins):
        file_list = sorted(b["files"])
        parts.append({
            "title": "Part %d of %d" % (i + 1, nparts),
            "files": [{"path": rel, "stubs": stubs[rel]} for rel in file_list],
            "stubs": sum(stubs[rel] for rel in file_list),
        })
    return parts, total


def tasks(name, folder, nparts):
    spec = repo_spec(name)
    if nparts < 1:
        raise BenchError("--parts must be at least 1")
    files = source_files(folder, spec["source"])
    if not files:
        if nparts != 1:
            raise BenchError("no files with stubs; cannot split into %d parts" % nparts)
        return {"repo": name, "parts": [], "total_stubs": 0}
    if nparts > len(files):
        raise BenchError("%d parts requested but only %d files have stubs"
                         % (nparts, len(files)))
    package = os.path.basename(spec["source"].rstrip("/"))
    adj = import_graph(files, package)
    parts, total = split_parts(files, adj, nparts)
    for part in parts:
        for f in part["files"]:
            f["stubs"] = int(f["stubs"])
    return {"repo": name, "parts": parts, "total_stubs": int(total)}


def first_commit(folder):
    r = git(folder, "rev-list", "--max-parents=0", "HEAD")
    if r.returncode != 0:
        raise BenchError("not a git repository or no commits in %s: %s"
                         % (folder, (r.stderr or "").strip()))
    commits = [line.strip() for line in r.stdout.splitlines() if line.strip()]
    if not commits:
        raise BenchError("no first commit in %s" % folder)
    return commits[0]


def restore_tests_if_changed(folder, tests_rel):
    """Check the tests folder against the first commit; restore it if changed."""
    base = first_commit(folder)
    r = git(folder, "diff", "--quiet", base, "--", tests_rel)
    if r.returncode == 0:
        return ""
    if r.returncode != 1:
        raise BenchError("git diff failed for %s: %s"
                         % (tests_rel, (r.stderr or "").strip()))
    restore = git(folder, "checkout", base, "--", tests_rel)
    if restore.returncode != 0:
        raise BenchError("could not restore %s from %s: %s"
                         % (tests_rel, base[:12], (restore.stderr or "").strip()))
    return "tests folder was changed; restored from the first commit"


def parse_junit(path):
    counts = {"passed": 0, "failed": 0, "errors": 0, "skipped": 0, "total": 0}
    if not os.path.exists(path):
        return counts
    try:
        root = ET.parse(path).getroot()
    except ET.ParseError:
        return counts
    for case in root.iter("testcase"):
        counts["total"] += 1
        if case.find("failure") is not None:
            counts["failed"] += 1
        elif case.find("error") is not None:
            counts["errors"] += 1
        elif case.find("skipped") is not None:
            counts["skipped"] += 1
        else:
            counts["passed"] += 1
    return counts


def stop_process(proc):
    """Stop a pytest process and everything it started."""
    try:
        if hasattr(os, "killpg"):
            os.killpg(proc.pid, signal.SIGTERM)
        else:
            proc.terminate()
    except (ProcessLookupError, PermissionError, OSError):
        pass
    try:
        proc.wait(timeout=2)
        return
    except subprocess.TimeoutExpired:
        pass
    try:
        if hasattr(os, "killpg"):
            os.killpg(proc.pid, signal.SIGKILL)
        else:
            proc.kill()
    except (ProcessLookupError, PermissionError, OSError):
        pass
    try:
        proc.wait(timeout=2)
    except subprocess.TimeoutExpired:
        pass


def run_tests(folder, tests_rel, timeout_s):
    python = os.path.join(folder, ".venv", "bin", "python")
    if not os.path.exists(python):
        raise BenchError("%s does not exist; run setup first" % python)
    with tempfile.TemporaryDirectory(prefix="commit0-grade-") as tmp:
        xml_path = os.path.join(tmp, "junit.xml")
        cmd = [python, "-m", "pytest", tests_rel,
               "--timeout", TEST_TIMEOUT, "-q", "-p", "no:cacheprovider",
               "--junitxml=" + xml_path]
        started = time.monotonic()
        proc = subprocess.Popen(cmd, cwd=folder, stdout=subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL, start_new_session=True)
        timed_out = False
        try:
            proc.wait(timeout=timeout_s)
        except subprocess.TimeoutExpired:
            timed_out = True
            stop_process(proc)
        seconds = time.monotonic() - started
        counts = parse_junit(xml_path)
        return counts, seconds, timed_out


def grade(name, folder, timeout_s=GRADE_TIMEOUT):
    spec = repo_spec(name)
    folder = os.path.abspath(folder)
    notes = []
    note = restore_tests_if_changed(folder, spec["tests"])
    if note:
        notes.append(note)
    counts, seconds, timed_out = run_tests(folder, spec["tests"], timeout_s)
    if timed_out:
        notes.append("timed out after %g seconds" % timeout_s)
    expected = EXPECTED.get(name)
    if expected is None:
        notes.append("no reference test count for %s; no rate" % name)
        rate = None
    else:
        rate = counts["passed"] / float(expected)
    return {
        "repo": name,
        "passed": counts["passed"],
        "failed": counts["failed"],
        "errors": counts["errors"],
        "skipped": counts["skipped"],
        "total": counts["total"],
        "seconds": round(seconds, 2),
        "expected": expected,
        "rate": rate,
        "note": "; ".join(notes),
    }


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Prepare and grade repositories from the Commit0 benchmark.")
    sub = parser.add_subparsers(dest="command", required=True)

    p = sub.add_parser("prepare", help="clone a base commit into a fresh git repo")
    p.add_argument("name")
    p.add_argument("folder")

    p = sub.add_parser("setup", help="print the venv setup command")
    p.add_argument("name")

    p = sub.add_parser("tasks", help="split the source stubs into parts (JSON)")
    p.add_argument("name")
    p.add_argument("folder")
    p.add_argument("--parts", type=int, required=True)

    p = sub.add_parser("grade", help="run the tests and print the result (JSON)")
    p.add_argument("name")
    p.add_argument("folder")
    p.add_argument("--timeout", type=float, default=GRADE_TIMEOUT)

    p = sub.add_parser("expected", help="print the reference passing test count")
    p.add_argument("name")

    args = parser.parse_args(argv)
    try:
        if args.command == "prepare":
            folder = prepare(args.name, args.folder)
            print("prepared %s in %s" % (args.name, folder))
        elif args.command == "setup":
            print(setup_command(args.name))
        elif args.command == "tasks":
            print(json.dumps(tasks(args.name, args.folder, args.parts), indent=1))
        elif args.command == "grade":
            print(json.dumps(grade(args.name, args.folder, args.timeout), indent=1))
        elif args.command == "expected":
            repo_spec(args.name)
            value = EXPECTED[args.name]
            print("None" if value is None else value)
        else:
            parser.error("unknown command")
    except BenchError as exc:
        sys.stderr.write("commit0.py: %s\n" % exc)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
