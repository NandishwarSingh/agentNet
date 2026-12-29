#!/usr/bin/python3 -I
"""The hook a worker's program calls around every tool (src/hook.simp), run
against a real git repository, with this test in the service's place."""
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
AGENTNET = os.path.join(os.path.dirname(os.path.dirname(HERE)), "build", "agentNet")
ENV = {"PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "HOME": "/var/empty",
       "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
       "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@localhost",
       "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@localhost"}

HELPER = "def format_price(a):\n    return a\n\n\ndef spare():\n    return 0\n\n\ndef other():\n    return 1\n"


def git(folder, *args, **env):
    r = subprocess.run(["git", "-C", folder] + list(args), env=dict(ENV, **env), capture_output=True, text=True)
    if r.returncode != 0:
        raise AssertionError("git %s: %s" % (" ".join(args), r.stderr))
    return r.stdout.strip()


class HookTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = os.path.realpath(tmp.name)
        self.team = os.path.join(self.root, "team.git")
        self.desk = os.path.join(self.root, "desk")     # where teammates' commits are made
        self.repo = os.path.join(self.root, "repo")     # the worker's copy
        self.mail = os.path.join(self.root, "mail")
        self.notes = 0
        os.makedirs(self.desk)
        git(self.desk, "init", "-q", "-b", "team")
        self.put(self.desk, "helper.py", HELPER)
        self.put(self.desk, "lib/util.py", "def util():\n    return 1\n")
        self.put(self.desk, "README", "hello\n")
        git(self.desk, "add", "-A")
        git(self.desk, "commit", "-q", "-m", "base")
        subprocess.run(["git", "clone", "-q", "--bare", self.desk, self.team], env=ENV, check=True)
        self.base = git(self.team, "rev-parse", "team")
        subprocess.run(["git", "clone", "-q", "--shared", self.team, self.repo], env=ENV, check=True)
        git(self.repo, "checkout", "-q", "--detach")
        for d in ("in", "out"):
            os.makedirs(os.path.join(self.mail, d))
        os.makedirs(os.path.join(self.repo, ".git/agentnet"))
        self.put(self.repo, ".git/agentnet/mail", self.mail)
        self.put(self.repo, ".git/agentnet/repo", self.repo)
        self.put(self.mail, "in/tip", self.base)
        self.put(self.mail, "out/base", self.base)

    def put(self, root, path, text):
        full = os.path.join(root, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "w") as f:
            f.write(text)

    def get(self, root, path):
        with open(os.path.join(root, path)) as f:
            return f.read()

    def land(self, files, what="a change", who="cc-b", piece="piece 12 (Currencies)"):
        """A teammate's change goes onto the team branch."""
        for path, text in files.items():
            if text is None:
                os.remove(os.path.join(self.desk, path))
            else:
                self.put(self.desk, path, text)
        git(self.desk, "add", "-A")
        git(self.desk, "commit", "-q", "-m", what + "\n\n" + piece, GIT_AUTHOR_NAME=who)
        git(self.desk, "push", "-q", self.team, "HEAD:team")
        tip = git(self.team, "rev-parse", "team")
        self.put(self.mail, "in/tip", tip)
        return tip

    def note(self, kind, text):
        self.notes += 1
        self.put(self.mail, "in/note-%d.txt" % self.notes, kind + "\n" + text + "\n")

    def hook(self, when, tool, raw=None, response=None, cwd=None, **tool_input):
        data = raw if raw is not None else json.dumps({
            "hook_event_name": "x", "cwd": cwd or self.repo, "tool_name": tool,
            "tool_input": tool_input, "tool_response": response or ""})
        r = subprocess.run([AGENTNET, "hook", when, self.repo], input=data, env=ENV, capture_output=True, text=True, timeout=30)
        self.assertEqual(r.returncode, 0, r.stderr)
        if not r.stdout.strip():
            return None
        out = json.loads(r.stdout)["hookSpecificOutput"]
        if when == "before":
            self.assertEqual(out["permissionDecision"], "deny")
            return out["permissionDecisionReason"]
        return out["additionalContext"]

    def read(self, path):
        self.hook("before", "Read", file_path=os.path.join(self.repo, path))
        return self.hook("after", "Read", file_path=os.path.join(self.repo, path))

    def cli(self, *args, code=0, cwd=None):
        r = subprocess.run([AGENTNET] + list(args), cwd=cwd or self.repo, env=ENV, capture_output=True, text=True, timeout=30)
        self.assertEqual(r.returncode, code, r.stdout + r.stderr)
        return r.stdout + r.stderr

    def hand_over(self):
        r = subprocess.run([AGENTNET, "hand-over", self.repo], env=ENV, capture_output=True, text=True, timeout=30)
        self.assertEqual(r.returncode, 0, r.stderr)
        head, rest = r.stdout.split("\n", 1)
        word, base, tree, n = head.split(" ")
        text = rest.encode()[:int(n)].decode()
        return word, base, tree, text, rest.encode()[int(n):].decode()

    def lines(self, path):
        full = os.path.join(self.mail, path)
        return self.get(self.mail, path).split() if os.path.exists(full) else []

    # ---- changes from others ----

    def test_nothing_new_says_nothing(self):
        self.assertIsNone(self.read("helper.py"))
        self.assertIsNone(self.hook("before", "Write", file_path=self.repo + "/x.py"))
        self.assertIsNone(self.hook("after", "Bash", command="ls"))

    def test_a_write_on_top_of_an_unseen_change_is_refused_once(self):
        self.read("helper.py")
        self.put(self.repo, "mine.txt", "mine\n")
        tip = self.land({"helper.py": HELPER.replace("format_price(a)", "show_price(a, cur)")}, "prices carry their currency")
        why = self.hook("before", "Write", file_path=self.repo + "/shop.py", content="x")
        self.assertIn("cc-b, piece 12 (Currencies): prices carry their currency", why)
        self.assertIn("+def show_price(a, cur):", why)
        self.assertIn("helper.py", why)
        self.assertIn("show_price", self.get(self.repo, "helper.py"))
        self.assertEqual(self.get(self.repo, "mine.txt"), "mine\n")
        self.assertEqual(self.lines("out/base"), [tip])
        self.assertIsNone(self.hook("before", "Write", file_path=self.repo + "/shop.py", content="x"))

    def test_after_a_tool_the_change_comes_with_the_result(self):
        self.read("helper.py")
        self.land({"helper.py": HELPER.replace("return 1", "return 2")}, "other is two")
        text = self.hook("after", "Bash", command="ls")
        self.assertIn("other is two", text)
        self.assertIsNone(self.hook("after", "Bash", command="ls"))

    def test_a_change_to_files_never_looked_at_is_merged_in_silence(self):
        self.read("README")
        tip = self.land({"lib/util.py": "def util():\n    return 5\n"})
        self.assertIsNone(self.hook("after", "Bash", command="ls"))
        self.assertIn("return 5", self.get(self.repo, "lib/util.py"))
        self.assertEqual(self.lines("out/base"), [tip])

    def test_the_login_is_not_for_tools_to_read(self):
        home = os.path.join(self.root, "home")
        self.put(home, ".commandcode/auth.json", "SECRET")
        self.put(home, ".claude/.credentials.json", "SECRET")
        self.put(home, ".claude/projects/notes.md", "fine")
        os.symlink(home + "/.commandcode/auth.json", self.repo + "/innocent.txt")
        os.symlink(home + "/.commandcode", self.repo + "/docs")
        old, ENV["HOME"] = ENV["HOME"], home
        self.addCleanup(ENV.__setitem__, "HOME", old)
        for tool, args in (("read_file", {"absolute_path": home + "/.commandcode/auth.json"}),
                           ("Read", {"file_path": self.repo + "/innocent.txt"}),
                           ("Read", {"file_path": "innocent.txt"}),
                           ("read_file", {"absolute_path": "~/.commandcode/auth.json"}),
                           ("read_file", {"absolute_path": home + "/.claude/../.commandcode/auth.json"}),
                           ("read_multiple_files", {"paths": ["README", home + "/.claude/.credentials.json"]}),
                           ("grep", {"pattern": "S", "path": home}), ("grep", {"pattern": "S", "path": "docs"}),
                           ("Grep", {"pattern": "S", "path": "/"}), ("Glob", {"pattern": "*", "directory": home + "/.claude"})):
            why = self.hook("before", tool, **args)
            self.assertIsNotNone(why, (tool, args))
            self.assertIn("login is kept", why)
        self.assertIsNone(self.hook("before", "Read", file_path=home + "/.claude/projects/notes.md"))
        self.assertIsNone(self.hook("before", "Read", file_path=self.repo + "/README"))
        self.assertIsNone(self.hook("before", "Write", file_path=self.repo + "/x", content=home + "/.commandcode/auth.json"))

    def setup_made(self, path, text):
        self.put(self.repo, path, text)
        with open(os.path.join(self.repo, ".git/agentnet-setup"), "a") as f:
            f.write(git(self.repo, "hash-object", "--", path) + " " + path + "\n")

    def test_what_the_setup_made_is_not_the_workers(self):
        self.setup_made("config local.json", "{}\n")
        self.setup_made("changed.json", "{}\n")
        self.put(self.repo, "changed.json", "{1}\n")
        self.put(self.repo, "own.txt", "mine\n")
        self.cli("land", "a file of my own, for the test")
        self.assertEqual(sorted(re.findall(r"^diff --git a/(.*) b/", self.get(self.mail, "out/land-1.diff"), re.M)), ["changed.json", "own.txt"])

    def test_the_team_wins_over_what_the_setup_made(self):
        self.setup_made("gen.txt", "generated\n")
        self.land({"gen.txt": "the team's\n"})
        self.hook("before", "Read", file_path=self.repo + "/README")
        self.assertEqual(self.get(self.repo, "gen.txt"), "the team's\n")
        self.assertEqual(self.get(self.mail, "out/base"), git(self.team, "rev-parse", "team"))

    def test_a_name_taken_away_matters_to_files_that_use_it(self):
        # helper.py was never opened, but what this worker wrote calls into it
        self.put(self.repo, "shop.py", "from helper import format_price\nprint(format_price(3))\n")
        self.hook("after", "Write", file_path=self.repo + "/shop.py")
        self.land({"helper.py": HELPER.replace("format_price", "show_price")}, "a clearer name")
        why = self.hook("before", "Write", file_path=self.repo + "/other.py")
        self.assertIn("names it renames, removes or changes: format_price", why)
        self.assertIn("+def show_price(a):", why)

    def test_a_name_that_only_looks_alike_does_not(self):
        self.put(self.repo, "shop.py", "def my_format_price_two():\n    return 1\n")
        self.hook("after", "Write", file_path=self.repo + "/shop.py")
        self.land({"helper.py": HELPER.replace("format_price", "show_price")}, "a clearer name")
        self.assertIsNone(self.hook("before", "Write", file_path=self.repo + "/other.py"))

    def test_the_file_about_to_be_written_counts_as_known(self):
        self.land({"lib/util.py": "def util():\n    return 5\n"})
        why = self.hook("before", "Edit", file_path=self.repo + "/lib/util.py", old_string="1", new_string="2")
        self.assertIn("return 5", why)

    def test_unfinished_changes_in_the_same_file_are_kept(self):
        self.read("helper.py")
        self.put(self.repo, "helper.py", HELPER.replace("return 1", "return 2"))
        self.hook("after", "Edit", file_path=self.repo + "/helper.py")
        self.land({"helper.py": HELPER.replace("format_price(a)", "show_price(a, cur)")})
        self.hook("after", "Bash", command="ls")
        text = self.get(self.repo, "helper.py")
        self.assertIn("show_price(a, cur)", text)
        self.assertIn("return 2", text)
        self.assertNotIn("<<<<", text)
        # what's left to hand in is the worker's own change and nothing else
        word, _base, _tree, _text, diff = self.hand_over()
        self.assertEqual(word, "clean")
        self.assertIn("+    return 2", diff)
        self.assertNotIn("show_price(a, cur):\n+", diff)
        self.assertEqual(diff.count("\n+    "), 1)

    def test_a_clash_shows_both_and_blocks_handing_in(self):
        self.read("helper.py")
        self.put(self.repo, "helper.py", HELPER.replace("return 1", "return 2"))
        self.hook("after", "Edit", file_path=self.repo + "/helper.py")
        self.land({"helper.py": HELPER.replace("return 1", "return 99")}, "other is 99")
        text = self.hook("after", "Bash", command="ls")
        self.assertIn("on the same lines in helper.py", text)
        got = self.get(self.repo, "helper.py")
        self.assertIn("<<<<<<< agentnet/yours\n    return 2\n=======\n    return 99\n>>>>>>> agentnet/team", got)
        self.assertIn("helper.py still has", self.cli("land", "my part of the work", code=1))
        self.assertEqual(self.hand_over()[0], "clash")
        self.put(self.repo, "helper.py", HELPER.replace("return 1", "return 101"))
        self.assertIn("Handed in: 1 file(s)", self.cli("land", "other is 101 now, for both uses"))

    def test_an_edit_of_the_same_size_in_the_same_second_counts(self):
        # git can't tell by size and time then, and reads the file only while
        # the index is no newer than it
        git(self.repo, "config", "core.trustctime", "false")
        path = os.path.join(self.repo, "helper.py")
        when = os.stat(path).st_mtime_ns - 10 ** 10
        os.utime(path, ns=(when, when))
        git(self.repo, "update-index", "--refresh")
        self.put(self.repo, "helper.py", HELPER.replace("spare", "extra"))
        os.utime(path, ns=(when, when))
        os.utime(os.path.join(self.repo, ".git/index"), ns=(when, when))
        self.assertIn("extra", self.hand_over()[-1])

    def test_deleted_and_new_files_arrive_too(self):
        self.read("lib/util.py")
        self.land({"lib/util.py": None, "lib/better.py": "x = 1\n"}, "util is gone")
        text = self.hook("after", "Bash", command="ls")
        self.assertIn("util is gone", text)
        self.assertFalse(os.path.exists(os.path.join(self.repo, "lib/util.py")))
        self.assertTrue(os.path.exists(os.path.join(self.repo, "lib/better.py")))

    def test_unusual_names(self):
        name = "docs/a b \u00e9 [x]*.txt"
        self.land({name: "one\n"})
        self.read(name)
        self.land({name: "two\n"}, "renumbered")
        why = self.hook("before", "Write", file_path=self.repo + "/x.py")
        self.assertIn("renumbered", why)
        self.assertEqual(self.get(self.repo, name), "two\n")

    def test_a_huge_change_is_cut(self):
        self.read("README")
        self.land({"README": "".join("line %d\n" % i for i in range(20000))})
        text = self.hook("after", "Bash", command="ls")
        self.assertLess(len(text), 10000)
        self.assertIn("cut here", text)

    # ---- handing in ----

    def handed(self, n):
        head = self.get(self.mail, "out/land-%d.txt" % n).split("\n")
        return head[0], head[1], head[2], self.get(self.mail, "out/land-%d.diff" % n)

    def test_a_part_can_land_while_its_lines_are_edited_further(self):
        self.put(self.repo, "helper.py", HELPER.replace("return 1", "return 2"))
        self.hook("after", "Edit", file_path=self.repo + "/helper.py")
        self.cli("land", "other is two now")
        base, tree, what, diff = self.handed(1)
        self.assertEqual((base, what), (self.base, "other is two now"))
        self.assertIn("+    return 2", diff)
        # the worker goes on with the very line it handed in
        self.put(self.repo, "helper.py", HELPER.replace("return 1", "return 3"))
        # somebody else lands first, near by, and then the part goes in on top
        self.land({"helper.py": HELPER.replace("return 0", "return 7")})
        self.hook("after", "Bash", command="ls")
        tip = self.land({"helper.py": HELPER.replace("return 0", "return 7").replace("return 1", "return 2")}, "other is two now", who="me")
        self.put(self.mail, "in/parts", "%s %s\n" % (tree, tip))
        self.hook("after", "Bash", command="ls")
        got = self.get(self.repo, "helper.py")
        self.assertNotIn("<<<<", got)
        self.assertIn("return 3", got)
        self.assertIn("return 7", got)
        word, base, _tree, _text, diff = self.hand_over()
        self.assertEqual((word, base), ("clean", tip))
        self.assertIn("-    return 2\n+    return 3", diff)

    def test_one_part_at_a_time(self):
        self.put(self.repo, "a.txt", "a\n")
        self.cli("land", "the first part")
        self.put(self.repo, "b.txt", "b\n")
        self.assertIn("still being checked", self.cli("land", "the second part", code=1))
        self.put(self.mail, "in/parts", "%s refused\n" % self.handed(1)[1])
        self.assertIn("Handed in: 2 file(s)", self.cli("land", "both parts, put right"))

    def test_land_looks_at_the_news_first(self):
        self.read("helper.py")
        self.put(self.repo, "a.txt", "a\n")
        self.land({"helper.py": HELPER.replace("return 1", "return 2")}, "other is two")
        out = self.cli("land", "my part of it", code=1)
        self.assertIn("other is two", out)
        self.assertIn("Handed in", self.cli("land", "my part of it"))

    def test_land_wants_a_sentence_and_changes(self):
        self.cli("land", "x", code=2)
        self.assertIn("nothing to hand in", self.cli("land", "nothing at all", code=1))

    # ---- notes ----

    def test_a_decision_stops_the_next_write_and_a_lesson_does_not(self):
        self.note("lesson", "cc-b learned: use realpath")
        self.assertIsNone(self.hook("before", "Write", file_path=self.repo + "/x.py"))
        self.assertIn("use realpath", self.hook("after", "Write", file_path=self.repo + "/x.py"))
        self.note("decision", "Settled: prices are integers of cents")
        why = self.hook("before", "Edit", file_path=self.repo + "/x.py")
        self.assertIn("integers of cents", why)
        self.assertIn("Nothing was written", why)
        self.assertEqual(self.lines("out/seen"), ["1", "2"])
        self.assertIsNone(self.hook("after", "Bash", command="ls"))

    def test_notes_left_at_the_end_come_with_the_hand_over(self):
        self.note("answer", "Use UTC everywhere")
        word, _b, _t, text, _d = self.hand_over()
        self.assertEqual(word, "notes")
        self.assertIn("Use UTC everywhere", text)
        self.assertEqual(self.hand_over()[0], "clean")

    def test_questions_and_lessons_go_out(self):
        self.cli("ask", "Cents or euros?")
        self.cli("ask", "And the rounding?", cwd=self.repo + "/lib")
        self.cli("learned", "the tests need TZ=UTC")
        self.assertEqual(self.get(self.mail, "out/ask-2.txt"), "And the rounding?")
        self.assertEqual(self.get(self.mail, "out/learned-1.txt"), "the tests need TZ=UTC")

    # ---- what was read and changed ----

    def test_files_are_noted_from_tools_and_commands(self):
        self.hook("after", "read_file", absolute_path=self.repo + "/README")
        self.hook("after", "Bash", command="cat lib/util.py | head; cat '../repo/helper.py'", cwd=self.repo)
        self.assertEqual(self.lines("out/reads"), ["README", "lib/util.py", "helper.py"])
        self.hook("after", "Grep", pattern="x", response="helper.py:3:x\nnowhere.py:4:y\n")
        self.assertEqual(len(self.lines("out/reads")), 3)
        self.put(self.repo, "made by shell.txt", "x")
        self.hook("after", "Bash", command="true")
        self.assertIn("made by shell.txt", self.get(self.mail, "out/edits"))
        self.assertEqual(self.lines("out/progress"), ["1"])
        self.hook("after", "Bash", command="true")
        self.assertEqual(self.lines("out/progress"), ["1"])

    def test_paths_outside_the_copy_are_never_noted(self):
        for p in ("/etc/hosts", self.repo + "/../desk/README", self.repo + "/.git/config", "../desk/README", "/../../etc/hosts"):
            self.hook("after", "Read", file_path=p)
        self.assertEqual(self.lines("out/reads"), [])

    # ---- nothing here may stop the worker ----

    def test_bad_input_is_let_through(self):
        for raw in ("", "{", "[]", "null", "{\"tool_name\": 5}", "{\"tool_name\":\"Write\",\"tool_input\":[1]}", "\x00\x01"):
            self.assertIsNone(self.hook("before", "", raw=raw))
            self.assertIsNone(self.hook("after", "", raw=raw))

    def test_a_tip_that_is_not_there_changes_nothing(self):
        for tip in ("", "0" * 40, "x" * 40, self.base[:10]):
            self.put(self.mail, "in/tip", tip)
            self.assertIsNone(self.read("helper.py"))
        self.assertEqual(self.lines("out/base"), [self.base])

    def test_without_a_team_only_notes_come_in(self):
        os.remove(self.mail + "/in/tip")
        os.remove(self.mail + "/out/base")
        self.note("boss", "Leave the README alone")
        self.assertIn("Leave the README alone", self.hook("before", "Write", file_path=self.repo + "/x"))
        self.assertIn("middle of a task", self.cli("land", "a part of the work", code=1))

    def test_hooks_at_the_same_time(self):
        self.read("helper.py")
        self.land({"helper.py": HELPER.replace("return 1", "return 2")}, "other is two")
        data = json.dumps({"cwd": self.repo, "tool_name": "Read", "tool_input": {"file_path": self.repo + "/README"}})
        ps = [subprocess.Popen([AGENTNET, "hook", "after", self.repo], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=ENV, text=True) for _ in range(8)]
        outs = [p.communicate(data, timeout=30)[0] for p in ps]
        self.assertEqual(sum("other is two" in o for o in outs), 1)
        self.assertEqual(git(self.repo, "status", "--porcelain"), "")

    def test_commands_outside_a_task(self):
        for c in (["land", "some part of it"], ["ask", "x"], ["learned", "x"], ["team"]):
            self.assertIn("middle of a task", self.cli(*c, code=1, cwd=self.root))


if __name__ == "__main__":
    if not os.path.exists(AGENTNET):
        sys.exit("build/agentNet isn't built")
    unittest.main()
