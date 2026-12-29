#!/usr/bin/python3 -I
"""Projects end to end: several workers on one team branch, with the real
service, sandbox, hooks and landing line. macOS only."""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from net import HELPER, Net, edit, read, say, shell, touch, wait_for, write  # noqa: E402

TEST = "/usr/bin/python3 check.py"


@unittest.skipUnless(sys.platform == "darwin", "the sandbox needs macOS")
class Projects(unittest.TestCase):
    def net(self, *workers, **kw):
        n = Net(workers, **kw)
        self.addCleanup(n.close)
        return n

    def test_a_change_reaches_the_other_worker_before_it_writes(self):
        n = self.net("w1", "w2")
        n.project("--test", TEST)
        renamed = HELPER.replace("format_price", "show_price")
        n.script("w1", "rename", read("helper.py"), wait_for("go"),
                 write("helper.py", renamed), write("check.py", "import helper\nassert helper.show_price(3)\n"),
                 shell("agentNet land 'format_price is now show_price, the same arguments'"), wait_for("end"), say("renamed it"))
        n.script("w2", "use", read("helper.py"), touch("read"), wait_for("go"),
                 write("shop.py", "from helper import format_price\nprint(format_price(3))\n", retry=True,
                       if_denied=[write("noticed", "yes")]),
                 write("shop.py", "from helper import show_price\nprint(show_price(3))\n"), say("built the shop"))
        a = n.piece("rename", "--worker", "w1", "--title", "Clear names")
        b = n.piece("use", "--worker", "w2", "--title", "The shop")
        n.up()
        n.wait("w2 to read the helper", lambda: n.reached("w2", "read"))
        n.signal("w1", "go")
        n.wait("the rename to land", lambda: n.one("SELECT count(*) FROM landings WHERE state = 'landed'") == 1)
        n.signal("w2", "go")
        n.finished(b)
        n.signal("w1", "end")
        n.finished(a)
        denied = n.seen("w2", "denied")
        self.assertEqual(len(denied), 1, denied)
        self.assertIn("format_price is now show_price", denied[0]["reason"])
        self.assertIn("+def show_price(a):", denied[0]["reason"])
        self.assertTrue(n.verdict(a).startswith("passed"), n.verdict(a))
        self.assertTrue(n.verdict(b).startswith("passed"), n.verdict(b))
        self.assertEqual(n.team("show", "team:shop.py"), "from helper import show_price\nprint(show_price(3))")
        self.assertIn("def show_price", n.team("show", "team:helper.py"))
        # the owner's repository is as it was, and the diff brings it all over
        self.assertIn("def format_price", open(n.repo + "/helper.py").read())
        out = n.cli("project", "shop", "diff")
        self.assertIn("shop.py", out)
        diff = open(out.rsplit("all of it: ", 1)[1].strip()).read()
        self.assertIn("+def show_price(a):", diff)

    def test_pieces_know_of_each_other_from_the_start(self):
        n = self.net("w1", "w2")
        n.project("--test", TEST)
        n.cli("project", "shop", "decide", "Money", "prices are whole cents", "floats round badly")
        n.cli("project", "shop", "learned", "the check needs helper.py at the root")
        n.script("w1", "one", write("one.py", "1\n"))
        n.script("w2", "two", write("two.py", "2\n"))
        a = n.piece("one", "--worker", "w1", "--title", "Piece one")
        b = n.piece("two", "--worker", "w2", "--title", "Piece two", "--after", str(a))
        n.up()
        n.finished(a, b)
        first, second = n.prompt("w1", "one"), n.prompt("w2", "two")
        for text in (first, second):
            self.assertIn("a shop that works", text)
            self.assertIn("prices are whole cents", text)
            self.assertIn("the check needs helper.py at the root", text)
        self.assertIn("Piece two", first)
        self.assertIn("Piece one", second)
        # the second one waited, and had the first one's work in its copy
        starts = dict(n.sql("SELECT id, started_at FROM tasks"))
        landed = n.one("SELECT settled_at FROM landings WHERE task_id = ?", a)
        self.assertGreaterEqual(starts[b], landed)
        self.assertEqual(n.team("log", "--format=%s", "team").splitlines()[:2], ["Piece two", "Piece one"])

    def test_two_changes_to_one_line_are_settled_by_the_worker(self):
        n = self.net("w1", "w2")
        n.project("--test", TEST)
        n.script("w1", "first", read("helper.py"), touch("ready"), wait_for("go"), edit("helper.py", "return a", "return a + 1"), say("plus one"))
        n.script("w2", "second", read("helper.py"), edit("helper.py", "return a", "return a * 2"), touch("ready"), wait_for("go"),
                 write("note.txt", "x\n", retry=True, if_denied=[
                     read("helper.py"),
                     shell("/usr/bin/python3 - <<'E'\nimport re\ns=open('helper.py').read()\n"
                           "s=re.sub(r'<<<<<<<.*?>>>>>>>[^\\n]*\\n','    return (a + 1) * 2\\n',s,flags=re.S)\nopen('helper.py','w').write(s)\nE")]),
                 say("both"))
        a = n.piece("first", "--worker", "w1")
        b = n.piece("second", "--worker", "w2")
        n.up()
        n.wait("both to be ready", lambda: n.reached("w1", "ready") and n.reached("w2", "ready"))
        n.signal("w1", "go")
        n.finished(a)
        n.signal("w2", "go")
        n.finished(b)
        self.assertIn("return (a + 1) * 2", n.team("show", "team:helper.py"))
        self.assertTrue(n.verdict(b).startswith("passed"), n.verdict(b))

    def test_a_part_that_breaks_the_test_stays_out_and_goes_back(self):
        n = self.net("w1")
        n.project("--test", TEST)
        n.script("w1", "break", write("helper.py", "def format_price(a):\n    return None\n"), say("done"))
        n.script("w1", "resume", write("helper.py", "def format_price(a):\n    return a or 0\n"), say("put right"))
        a = n.piece("break", "--title", "Prices")
        n.up()
        n.finished(a)
        self.assertTrue(n.verdict(a).startswith("passed"), n.verdict(a))
        self.assertEqual([r[0] for r in n.sql("SELECT state FROM landings ORDER BY id")], ["refused", "landed"])
        told = n.prompt("w1", "resume")
        self.assertTrue(told.startswith("Your part"), told[:200])
        self.assertIn("AssertionError", told)
        self.assertIn("return a or 0", n.team("show", "team:helper.py"))

    def test_the_boss_hears_of_it_after_two_tries(self):
        n = self.net("w1")
        n.project("--test", "false")
        n.script("w1", "hopeless", write("a.txt", "a\n"))
        n.script("w1", "resume", write("b.txt", "b\n"))
        a = n.piece("hopeless", "--title", "Hopeless")
        n.up()
        n.finished(a)
        self.assertTrue(n.verdict(a).startswith("failed"), n.verdict(a))
        self.assertEqual(n.one("SELECT count(*) FROM landings WHERE state = 'refused'"), 3)
        self.assertEqual(n.team("rev-list", "--count", "team"), "1")

    def test_what_can_run_by_itself_waits_for_the_boss(self):
        n = self.net("w1")
        n.project("--test", TEST)
        n.script("w1", "risky", write("setup.py", "print('hello')\n"), say("packaged"))
        a = n.piece("risky")
        n.up()
        n.wait("it to be held", lambda: n.one("SELECT state FROM landings") == "held")
        out = n.cli("wait", a, ok=False)
        self.assertIn("setup.py: runs when the package is installed", out)
        self.assertEqual(n.team("rev-list", "--count", "team"), "1")
        n.cli("landing", 1, "let-in")
        n.finished(a)
        self.assertTrue(n.verdict(a).startswith("passed"), n.verdict(a))
        self.assertEqual(n.team("rev-list", "--count", "team"), "2")

    def test_a_question_is_answered_in_the_middle_of_a_run(self):
        n = self.net("w1")
        n.project("--test", TEST)
        n.script("w1", "ask", shell("agentNet ask 'Cents or euros?'"), touch("asked"), wait_for("go"),
                 write("price.py", "euros = True\n", retry=True), say("done"))
        a = n.piece("ask")
        n.up()
        n.wait("the question", lambda: n.one("SELECT count(*) FROM events WHERE kind = 'asks'") == 1)
        self.assertIn("Cents or euros?", n.cli("wait", a, ok=False))
        self.assertIn("Cents or euros?", n.cli("project", "shop"))
        n.cli("answer", a, "Cents, always.")
        n.signal("w1", "go")
        n.finished(a)
        self.assertIn("Cents, always.", n.seen("w1", "denied")[0]["reason"])
        self.assertNotIn("asks: ", n.cli("project", "shop"))

    def test_a_decision_reaches_running_workers(self):
        n = self.net("w1")
        n.project("--test", TEST)
        n.script("w1", "work", touch("ready"), wait_for("go"), write("a.py", "a\n", retry=True), say("done"))
        a = n.piece("work")
        n.up()
        n.wait("it to run", lambda: n.reached("w1", "ready"))
        self.assertIn("1 running worker is told", n.cli("project", "shop", "decide", "Style", "four spaces"))
        n.signal("w1", "go")
        n.finished(a)
        self.assertIn("four spaces", n.seen("w1", "denied")[0]["reason"])

    def test_a_new_test_reaches_running_workers(self):
        n = self.net("w1")
        n.project("--test", "false")
        n.script("w1", "work", touch("ready"), wait_for("go"), write("a.py", "a\n", retry=True), say("done"))
        a = n.piece("work")
        n.up()
        n.wait("it to run", lambda: n.reached("w1", "ready"))
        n.cli("project", "shop", "set", "test", "test -f a.py")
        n.signal("w1", "go")
        n.finished(a)
        self.assertIn("has to pass is now: test -f a.py", n.seen("w1", "denied")[0]["reason"])
        self.assertTrue(n.verdict(a).startswith("passed"), n.verdict(a))

    def test_a_note_to_a_task_on_its_own(self):
        n = self.net("w1")
        n.script("w1", "alone", touch("ready"), wait_for("go"), write("a.py", "a\n", retry=True), say("done"))
        n.cli("task", "script:alone", "--repo", n.repo, "--test", "test -f a.py")
        n.up()
        n.wait("it to run", lambda: n.reached("w1", "ready"))
        n.cli("answer", 1, "Use tabs.")
        n.signal("w1", "go")
        n.finished(1)
        self.assertIn("Use tabs.", n.seen("w1", "denied")[0]["reason"])
        self.assertTrue(n.verdict(1).startswith("passed"), n.verdict(1))

    def test_a_quiet_run_hands_over_to_a_fresh_one(self):
        n = self.net("w1", AGENTNET_QUIET_MS="3000")
        n.project("--test", TEST)
        n.script("w1", "slow.1", write("half.py", "half\n"), say("started"), wait_for("never", 60))
        n.script("w1", "slow.2", shell("cat half.py"), write("whole.py", "whole\n"), say("finished"))
        a = n.piece("slow")
        n.up()
        n.finished(a)
        self.assertTrue(n.verdict(a).startswith("passed"), n.verdict(a))
        self.assertIn("Somebody worked on this piece before you", n.prompt("w1", "slow", 2))
        self.assertEqual(n.team("show", "team:half.py"), "half")
        self.assertEqual(n.team("show", "team:whole.py"), "whole")

    def test_runs_that_get_nowhere_end(self):
        n = self.net("w1", AGENTNET_QUIET_MS="1500")
        n.project("--test", TEST)
        n.script("w1", "stuck", wait_for("never", 60))
        a = n.piece("stuck")
        n.up()
        n.finished(a)
        self.assertEqual(n.state(a), "failed")
        self.assertIn("two runs in a row changed nothing", n.one("SELECT result FROM tasks"))

    def test_the_setup_is_done_once_and_copied(self):
        n = self.net("w1", "w2")
        n.project("--test", "test -f node_modules/dep && " + TEST, "--setup", "sleep 1; mkdir -p node_modules; echo x > node_modules/dep; echo a > 'odd [name].txt'; mkdir -p 'out put'; echo b > 'out put/b'; pwd > node_modules/where")
        n.script("w1", "one", shell("cat node_modules/dep"), write("one.py", "1\n"))
        n.script("w2", "two", shell("cat node_modules/dep"), write("two.py", "2\n"))
        a, b = n.piece("one", "--worker", "w1"), n.piece("two", "--worker", "w2")
        n.up()
        n.finished(a, b)
        for w, t in (("w1", a), ("w2", b)):
            self.assertEqual(n.seen(w, "ran")[0]["output"].strip(), "x")
            self.assertTrue(n.verdict(t).startswith("passed"), n.verdict(t))
        self.assertEqual(n.one("SELECT warm FROM projects"), 1)
        # what the setup made isn't anybody's work
        self.assertEqual(n.team("ls-tree", "-r", "--name-only", "team").split("\n"), ["check.py", "helper.py", "one.py", "two.py"])

    def test_a_setup_that_cannot_run_twice_starts_over(self):
        n = self.net("w1", AGENTNET_WARM_MS="1")
        n.project("--test", TEST, "--setup", "mkdir made; echo x > made/dep")
        n.script("w1", "one", write("one.py", "1\n"))
        a = n.piece("one")
        n.up()
        n.finished(a)
        n.wait("the copy to be made again", lambda: n.one("SELECT warm FROM projects") > 1)
        self.assertEqual(n.one("SELECT warm_error FROM projects"), "")

    def test_a_setup_that_breaks_later_stops_nobody(self):
        n = self.net("w1", AGENTNET_WARM_MS="1")
        n.project("--test", TEST, "--setup", "test ! -f broken")
        n.script("w1", "one", write("broken", "1\n"))
        n.script("w1", "two", write("two.py", "2\n"), shell("rm broken"))
        a = n.piece("one")
        n.up()
        n.finished(a)
        n.wait("the setup to fail", lambda: n.one("SELECT warm_error FROM projects") != "")
        self.assertIn("go on with the copy from then", n.one("SELECT detail FROM events WHERE kind = 'project' ORDER BY id DESC"))
        b = n.piece("two")
        n.finished(b)
        self.assertTrue(n.verdict(b).startswith("passed"), n.verdict(b))
        n.wait("the next copy to be fine", lambda: n.one("SELECT warm_error FROM projects") == "")

    def test_a_setup_that_fails_is_reported(self):
        n = self.net("w1")
        n.project("--test", TEST, "--setup", "echo no such package; exit 3")
        n.script("w1", "one", write("one.py", "1\n"))
        a = n.piece("one")
        n.up()
        n.wait("the setup to fail", lambda: n.one("SELECT warm_error FROM projects") != "")
        out = n.cli("wait", a, ok=False)
        self.assertIn("can't be set up", out)
        self.assertIn("no such package", out)
        n.cli("project", "shop", "set", "setup", "true")
        n.finished(a)
        self.assertTrue(n.verdict(a).startswith("passed"), n.verdict(a))

    def test_a_claude_code_worker_hears_it_too(self):
        n = self.net("w1", claude=("c1",))
        n.project("--test", TEST)
        n.script("w1", "rename", write("helper.py", HELPER.replace("spare", "extra")), say("renamed spare"))
        n.script("c1", "use", read("helper.py"), touch("read"), wait_for("go"),
                 write("shop.py", "from helper import spare\n", retry=True), say("done"))
        b = n.piece("use", "--worker", "c1", "--title", "The shop")
        n.up()
        n.wait("c1 to read the helper", lambda: n.reached("c1", "read"))
        a = n.piece("rename", "--worker", "w1", "--title", "Clear names")
        n.finished(a)
        n.signal("c1", "go")
        n.finished(b)
        self.assertIn("+def extra():", n.seen("c1", "denied")[0]["reason"])
        self.assertTrue(n.verdict(b).startswith("passed"), n.verdict(b))

    def test_a_task_sent_back_after_it_landed_lands_again(self):
        n = self.net("w1")
        n.project("--test", TEST)
        n.script("w1", "one", write("one.py", "1\n"), say("one"))
        n.script("w1", "resume", write("one.py", "1\n2\n"), say("two as well"))
        a = n.piece("one", "--title", "Numbers")
        n.up()
        n.finished(a)
        n.cli("answer", a, "Add the two as well.")
        n.wait("it to land again", lambda: n.one("SELECT count(*) FROM landings WHERE state = 'landed'") == 2)
        self.assertEqual(n.team("show", "team:one.py"), "1\n2")
        self.assertIn("The boss read what you did", n.prompt("w1", "resume"))

    def test_the_session_runs_a_project_with_its_tools(self):
        n = self.net("w1")
        text, bad = n.tool("project_new", name="shop", repo=n.repo, goal="a shop", test=TEST)
        self.assertFalse(bad, text)
        self.assertIn("your repository isn't touched", text)
        self.assertTrue(n.tool("project_new", name="shop", repo=n.repo, goal="again")[1])
        self.assertTrue(n.tool("task_create", instructions="x", project="nope")[1])
        self.assertTrue(n.tool("task_create", instructions="x", project="shop", repo=n.repo)[1])
        self.assertTrue(n.tool("task_create", instructions="x", project="shop", after="77")[1])
        n.script("w1", "one", write("one.py", "1\n"), shell("agentNet land 'the first number, on its own'"), touch("ready"),
                 wait_for("go"), write("setup.py", "2\n", retry=True), say("both"))
        text, bad = n.tool("task_create", instructions="script:one", project="shop", title="Numbers")
        self.assertFalse(bad, text)
        n.up()
        n.wait("the first part", lambda: n.one("SELECT count(*) FROM landings WHERE state = 'landed'") == 1)
        self.assertIn("told before anything else", n.tool("project_decide", name="shop", topic="Digits", text="arabic")[0])
        self.assertIn("project shop: 0 of 1 piece finished, 1 part landed\n  w1: Numbers, changing one.py", n.cli("status"))
        n.signal("w1", "go")
        n.wait("the last part to be held", lambda: n.one("SELECT count(*) FROM landings WHERE state = 'held'") == 1)
        text = n.tool("project_status", name="shop")[0]
        for part in ("a shop", "Digits: arabic", "2 held: Numbers", "the first number, on its own"):
            self.assertIn(part, text)
        self.assertIn("landing-2.diff", n.tool("task_result", id=1)[0])
        self.assertFalse(n.tool("landing_decide", id=2, let_in=True)[1])
        n.finished(1)
        text = n.tool("project_diff", name="shop")[0]
        path = text.split("diff file: ")[1].split(" (made")[0]
        with open(path) as f:
            self.assertIn("+++ b/setup.py", f.read())

    def test_a_sessions_tasks_share_a_branch_without_asking_for_it(self):
        n = self.net("w1", "w2")
        n.script("w1", "one", read("helper.py"), touch("ready"), wait_for("go"),
                 write("cart.py", "from helper import extra\n", retry=True), say("the cart"))
        n.script("w2", "two", edit("helper.py", "spare", "extra"), say("renamed spare"))
        text, bad = n.tool("task_create", instructions="script:one", repo=n.repo, worker="w1", test="test -f cart.py")
        self.assertFalse(bad, text)
        self.assertIn("on a shared branch of its own, the project repo;", text)
        text, bad = n.tool("task_create", instructions="script:two", repo=n.repo, worker="w2")
        self.assertIn("It joins the project repo,", text)
        n.up()
        n.wait("the first to read", lambda: n.reached("w1", "ready"))
        n.finished(2)
        n.signal("w1", "go")
        n.finished(1)
        self.assertIn("extra", n.seen("w1", "denied")[0]["reason"])
        self.assertTrue(n.verdict(1).startswith("passed"), n.verdict(1))
        # that's over, so the next one starts afresh from the owner's repo
        self.assertIn("the project repo-2;", n.tool("task_create", instructions="x", repo=n.repo, worker="w1")[0])
        # and one that's refused leaves no project behind
        self.assertTrue(n.tool("task_create", instructions="x", repo=n.repo, base="HEAD~7")[1])
        n.cli("cancel", 3)
        self.assertTrue(n.tool("task_create", instructions="x", repo=n.repo, worker="nobody")[1])
        self.assertEqual(n.one("SELECT count(*) FROM projects"), 2)

    def test_what_is_held_is_asked_about_once(self):
        n = self.net("w1")
        n.project("--test", TEST)
        n.script("w1", "one", write("setup.py", "2\n"), shell("agentNet land 'the setup'"), say("done"))
        a = n.piece("one")
        n.up()
        n.wait("the run to end", lambda: n.state(a) == "done")
        n.wait("the part to be held", lambda: n.one("SELECT count(*) FROM landings WHERE state = 'held'") == 1)
        n.cli("landing", 1, "let-in")
        n.finished(a)
        self.assertEqual(n.one("SELECT count(*) FROM events WHERE kind = 'held'"), 1)
        self.assertTrue(n.verdict(a).startswith("passed"), n.verdict(a))

    def test_an_effort_the_model_does_not_take_is_changed(self):
        n = self.net("w1")
        box = os.path.join(n.boxes["w1"], ".local", "bin", "command-code")
        os.rename(box, box + "-real")
        with open(box, "w") as f:
            f.write('#!/bin/sh\ncase "$*" in *medium*) echo "Unknown effort \\"medium\\". Supported: off, low, high, max." >&2; exit 1;; esac\n'
                    'exec "$0-real" "$@"\n')
        os.chmod(box, 0o755)
        n.script("w1", "one", write("one.py", "1\n"), say("one"))
        n.cli("task", "script:one", "--repo", n.repo, "--effort", "medium", "--test", "true")
        n.up()
        n.finished(1)
        self.assertTrue(n.verdict(1).startswith("passed"), n.log())
        self.assertIn("doesn't take effort medium here; using high", n.log())

    def test_the_service_can_be_stopped_in_the_middle(self):
        n = self.net("w1")
        n.project("--test", TEST)
        n.script("w1", "long.1", write("half.py", "half\n"), touch("ready"), wait_for("never", 60))
        n.script("w1", "long.2", shell("cat half.py"), write("rest.py", "rest\n"), say("all of it"))
        a = n.piece("long")
        n.up()
        n.wait("it to have written", lambda: n.reached("w1", "ready"))
        n.cli("down")
        n.up()
        n.finished(a)
        self.assertTrue(n.verdict(a).startswith("passed"), n.verdict(a))
        self.assertEqual(n.team("show", "team:half.py"), "half")
        self.assertEqual(n.team("show", "team:rest.py"), "rest")


if __name__ == "__main__":
    unittest.main()
