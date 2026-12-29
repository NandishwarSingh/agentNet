#!/usr/bin/env python3
"""Tests for tools/bench/commit0.py (unittest, no network)."""

import ast
import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import commit0  # noqa: E402

SCRIPT = os.path.join(HERE, "commit0.py")


def run(cmd, cwd=None, env=None):
    return subprocess.run(cmd, cwd=cwd, env=env, capture_output=True, text=True)


def make_git_repo(folder, files, branch="commit0_combined"):
    os.makedirs(folder, exist_ok=True)
    run(["git", "init", "--quiet"], cwd=folder)
    run(["git", "-C", folder, "config", "user.name", "bench"])
    run(["git", "-C", folder, "config", "user.email", "bench@example.invalid"])
    if branch:
        run(["git", "-C", folder, "checkout", "--quiet", "-b", branch])
    for rel, text in files.items():
        path = os.path.join(folder, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)
    run(["git", "-C", folder, "add", "-A"])
    env = dict(os.environ, GIT_AUTHOR_NAME="bench", GIT_AUTHOR_EMAIL="bench@example.invalid",
               GIT_COMMITTER_NAME="bench", GIT_COMMITTER_EMAIL="bench@example.invalid")
    r = run(["git", "-C", folder, "commit", "--quiet", "--no-gpg-sign", "-m", "first"], env=env)
    if r.returncode != 0:
        raise AssertionError("git commit failed: " + r.stderr)


def fake_python_script(xml_body):
    return "#!/bin/sh\n" \
        "out=\"\"\n" \
        "for arg in \"$@\"; do\n" \
        "  case \"$arg\" in\n" \
        "    --junitxml=*) out=\"${arg#--junitxml=}\" ;;\n" \
        "  esac\n" \
        "done\n" \
        "cat > \"$out\" <<'XML'\n" + xml_body + "XML\n" \
        "exit 1\n"


IMPORT_ERROR_XML = """\
<?xml version="1.0" encoding="utf-8"?>
<testsuites>
  <testsuite name="pytest" errors="1" failures="0" skipped="0" tests="1">
    <testcase classname="" name="tests/test_x.py" time="0.001">
      <error message="collection failure">ImportError: no module named x</error>
    </testcase>
  </testsuite>
</testsuites>
"""


class PrepareTests(unittest.TestCase):
    def test_refuses_unknown_repo(self):
        with tempfile.TemporaryDirectory() as d:
            with self.assertRaises(commit0.BenchError):
                commit0.prepare("nope", os.path.join(d, "out"))

    def test_refuses_nonempty_folder(self):
        with tempfile.TemporaryDirectory() as d:
            folder = os.path.join(d, "nonempty")
            os.makedirs(folder)
            with open(os.path.join(folder, "file.txt"), "w") as f:
                f.write("x")
            with self.assertRaises(commit0.BenchError) as ctx:
                commit0.prepare("voluptuous", folder)
            self.assertIn("not empty", str(ctx.exception))

    def test_refuses_file_as_folder(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "file")
            with open(path, "w") as f:
                f.write("x")
            with self.assertRaises(commit0.BenchError):
                commit0.prepare("voluptuous", path)

    def test_refuses_wrong_base_commit_using_local_source(self):
        with tempfile.TemporaryDirectory() as d:
            sources = os.path.join(d, "sources")
            make_git_repo(os.path.join(sources, "voluptuous"),
                          {"voluptuous/__init__.py": "def f():\n    pass\n"})
            target = os.path.join(d, "target")
            env = dict(os.environ, COMMIT0_REPO_BASE=sources)
            with mock.patch.dict(os.environ, env):
                with self.assertRaises(commit0.BenchError) as ctx:
                    commit0.prepare("voluptuous", target)
            self.assertIn("does not start with expected base", str(ctx.exception))
            self.assertFalse(os.path.exists(os.path.join(target, ".git")))

    def test_add_venv_ignore(self):
        with tempfile.TemporaryDirectory() as d:
            self.assertTrue(commit0.add_venv_ignore(d))
            with open(os.path.join(d, ".gitignore")) as f:
                self.assertEqual(f.read(), ".venv/\n")
            self.assertFalse(commit0.add_venv_ignore(d))
            with open(os.path.join(d, ".gitignore"), "w") as f:
                f.write("build/\n/.venv\n")
            self.assertFalse(commit0.add_venv_ignore(d))

    def test_add_venv_ignore_keeps_missing_newline(self):
        with tempfile.TemporaryDirectory() as d:
            with open(os.path.join(d, ".gitignore"), "w") as f:
                f.write("build/")
            self.assertTrue(commit0.add_venv_ignore(d))
            with open(os.path.join(d, ".gitignore")) as f:
                self.assertEqual(f.read(), "build/\n.venv/\n")


class TasksTests(unittest.TestCase):
    def make_tree(self):
        tmp = tempfile.TemporaryDirectory()
        root = tmp.name
        src = os.path.join(root, "src", "marshmallow")
        os.makedirs(src)
        return tmp, root, src

    def write(self, src, name, text):
        with open(os.path.join(src, name), "w") as f:
            f.write(text)

    def test_counts_stubs_with_docstrings(self):
        text = (
            "def a():\n"
            "    pass\n"
            "def b():\n"
            "    \"\"\"doc\"\"\"\n"
            "    pass\n"
            "class C:\n"
            "    def m(self):\n"
            "        'doc'\n"
            "        pass\n"
            "    async def am(self):\n"
            "        pass\n"
            "def real():\n"
            "    return 1\n"
            "def doc_only():\n"
            "    'doc'\n"
        )
        self.assertEqual(commit0.count_stubs(ast.parse(text)), 4)

    def test_tasks_json_schema_and_stability(self):
        tmp, root, src = self.make_tree()
        self.addCleanup(tmp.cleanup)
        self.write(src, "stubs.py", "def a():\n    pass\ndef b():\n    'd'\n    pass\n")
        self.write(src, "real.py", "def f():\n    return 1\n")
        env = dict(os.environ)
        first = run([sys.executable, SCRIPT, "tasks", "marshmallow", root,
                     "--parts", "1"], env=env)
        second = run([sys.executable, SCRIPT, "tasks", "marshmallow", root,
                      "--parts", "1"], env=env)
        self.assertEqual(first.returncode, 0, first.stderr)
        self.assertEqual(first.stdout, second.stdout)
        data = json.loads(first.stdout)
        self.assertEqual(data["repo"], "marshmallow")
        self.assertEqual(data["total_stubs"], 2)
        self.assertEqual(len(data["parts"]), 1)
        files = data["parts"][0]["files"]
        self.assertEqual([f["path"] for f in files], ["src/marshmallow/stubs.py"])
        self.assertEqual(files[0]["stubs"], 2)
        self.assertEqual(data["parts"][0]["stubs"], 2)

    def test_importing_files_stay_together(self):
        tmp, root, src = self.make_tree()
        self.addCleanup(tmp.cleanup)
        self.write(src, "__init__.py", "")
        self.write(src, "a.py",
                   "from .b import thing\n"
                   "def a1():\n    pass\ndef a2():\n    pass\n")
        self.write(src, "b.py",
                   "import marshmallow.a\n"
                   "def b1():\n    pass\ndef b2():\n    pass\n")
        self.write(src, "c.py", "def c1():\n    pass\ndef c2():\n    pass\n")
        self.write(src, "d.py", "def d1():\n    pass\ndef d2():\n    pass\n")
        data = commit0.tasks("marshmallow", root, 2)
        self.assertEqual(len(data["parts"]), 2)
        self.assertEqual(data["total_stubs"], 8)
        together = None
        for part in data["parts"]:
            paths = {os.path.basename(f["path"]) for f in part["files"]}
            self.assertNotIn("__init__.py", paths)
            self.assertLessEqual(part["stubs"], 6)  # 1.5 * average (4)
            if "a.py" in paths and "b.py" in paths:
                together = paths
        self.assertIsNotNone(together, "a.py and b.py should share a part")
        self.assertEqual(data, commit0.tasks("marshmallow", root, 2))

    def test_too_many_parts(self):
        tmp, root, src = self.make_tree()
        self.addCleanup(tmp.cleanup)
        self.write(src, "a.py", "def a():\n    pass\n")
        with self.assertRaises(commit0.BenchError):
            commit0.tasks("marshmallow", root, 2)


class SetupTests(unittest.TestCase):
    def test_uv_command(self):
        cmd = commit0.setup_command("marshmallow", use_uv=True)
        self.assertIn("uv venv --python 3.10 .venv", cmd)
        self.assertIn("uv pip install --python .venv/bin/python", cmd)
        self.assertIn(".[dev]", cmd)
        self.assertIn("pytest pytest-timeout", cmd)

    def test_fallback_command(self):
        cmd = commit0.setup_command("imapclient", use_uv=False)
        self.assertIn("python3 -m venv .venv", cmd)
        self.assertIn(".venv/bin/pip install", cmd)
        self.assertIn("requirements-dev.txt", cmd)
        self.assertIn("pytest pytest-timeout", cmd)

    def test_jinja_requirements(self):
        cmd = commit0.setup_command("jinja", use_uv=True)
        self.assertIn("requirements/dev.txt", cmd)
        self.assertIn("requirements/tests.txt", cmd)


class GradeTests(unittest.TestCase):
    def test_parse_junit_import_error(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "junit.xml")
            with open(path, "w") as f:
                f.write(IMPORT_ERROR_XML)
            counts = commit0.parse_junit(path)
        self.assertEqual(counts, {"passed": 0, "failed": 0, "errors": 1,
                                  "skipped": 0, "total": 1})

    def test_parse_junit_counts_all_kinds(self):
        xml = (
            "<testsuite tests='4'>"
            "<testcase name='p'/>"
            "<testcase name='f'><failure/></testcase>"
            "<testcase name='e'><error/></testcase>"
            "<testcase name='s'><skipped/></testcase>"
            "</testsuite>"
        )
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "junit.xml")
            with open(path, "w") as f:
                f.write(xml)
            counts = commit0.parse_junit(path)
        self.assertEqual(counts, {"passed": 1, "failed": 1, "errors": 1,
                                  "skipped": 1, "total": 4})
        self.assertEqual(commit0.parse_junit(os.path.join(d, "missing.xml")),
                         {"passed": 0, "failed": 0, "errors": 0,
                          "skipped": 0, "total": 0})

    def test_grade_restores_changed_tests_and_parses_import_error(self):
        with tempfile.TemporaryDirectory() as d:
            folder = os.path.join(d, "repo")
            original = "def test_original():\n    assert True\n"
            make_git_repo(folder, {"tests/test_x.py": original}, branch=None)
            with open(os.path.join(folder, "tests", "test_x.py"), "w") as f:
                f.write("def test_changed():\n    assert False\n")
            venv_bin = os.path.join(folder, ".venv", "bin")
            os.makedirs(venv_bin)
            python = os.path.join(venv_bin, "python")
            with open(python, "w") as f:
                f.write(fake_python_script(IMPORT_ERROR_XML))
            os.chmod(python, os.stat(python).st_mode | stat.S_IEXEC)

            result = commit0.grade("marshmallow", folder, timeout_s=10)
            with open(os.path.join(folder, "tests", "test_x.py")) as f:
                restored = f.read()

        self.assertEqual(restored, original)
        self.assertIn("restored from the first commit", result["note"])
        self.assertEqual(result["repo"], "marshmallow")
        self.assertEqual(result["passed"], 0)
        self.assertEqual(result["failed"], 0)
        self.assertEqual(result["errors"], 1)
        self.assertEqual(result["skipped"], 0)
        self.assertEqual(result["total"], 1)
        self.assertEqual(result["expected"], 1229)
        self.assertEqual(result["rate"], 0.0)
        self.assertIsInstance(result["seconds"], (int, float))

    def test_grade_without_reference_count_has_no_rate(self):
        with tempfile.TemporaryDirectory() as d:
            folder = os.path.join(d, "repo")
            make_git_repo(folder, {"tests/test_x.py": "x = 1\n"}, branch=None)
            venv_bin = os.path.join(folder, ".venv", "bin")
            os.makedirs(venv_bin)
            python = os.path.join(venv_bin, "python")
            with open(python, "w") as f:
                f.write(fake_python_script(IMPORT_ERROR_XML))
            os.chmod(python, os.stat(python).st_mode | stat.S_IEXEC)

            with mock.patch.dict(commit0.EXPECTED, {"marshmallow": None}):
                result = commit0.grade("marshmallow", folder, timeout_s=10)
        self.assertIsNone(result["expected"])
        self.assertIsNone(result["rate"])
        self.assertIn("no reference test count", result["note"])

    def test_restore_tests_if_changed_no_change(self):
        with tempfile.TemporaryDirectory() as d:
            folder = os.path.join(d, "repo")
            make_git_repo(folder, {"tests/test_x.py": "x = 1\n"}, branch=None)
            self.assertEqual(commit0.restore_tests_if_changed(folder, "tests"), "")


class ExpectedTests(unittest.TestCase):
    def test_expected_values_and_command(self):
        self.assertEqual(commit0.EXPECTED["voluptuous"], 149)
        self.assertEqual(commit0.EXPECTED["marshmallow"], 1229)
        r = run([sys.executable, SCRIPT, "expected", "voluptuous"])
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout.strip(), "149")


if __name__ == "__main__":
    unittest.main()
