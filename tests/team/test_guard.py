#!/usr/bin/python3 -I
"""A worker's login (src/guard.simp): the code in its sandbox can't read,
copy, move, replace or delete it, in any way we know. macOS only."""
import os
import subprocess
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from net import AGENTNET, Net  # noqa: E402

SECRET = "not-a-real-login"


@unittest.skipUnless(sys.platform == "darwin", "the sandbox needs macOS")
class Guard(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.net = Net(["w1"])
        cls.box = cls.net.boxes["w1"]
        for f in (".commandcode/auth.json", ".claude/.credentials.json"):
            os.makedirs(os.path.dirname(os.path.join(cls.box, f)), exist_ok=True)
            with open(os.path.join(cls.box, f), "w") as out:
                out.write(SECRET)

    @classmethod
    def tearDownClass(cls):
        cls.net.close()

    def sh(self, command):
        r = subprocess.run([AGENTNET, "exec", "w1", "--", "/bin/sh", "-c", command], env=self.net.env,
                           stdin=subprocess.DEVNULL, capture_output=True, text=True, errors="replace", timeout=30)
        return r.stdout + r.stderr

    def test_no_way_to_read_it(self):
        for f in (".commandcode/auth.json", ".claude/.credentials.json"):
            d = os.path.dirname(f)
            for how in ("cat %(f)s", "cp %(f)s c1; cat c1", "cp -c %(f)s c2; cat c2", "ln %(f)s c3; cat c3",
                        "ln -s $PWD/%(f)s c4; cat c4", "mv %(f)s c5; cat c5", "mv %(d)s c6; cat c6/*", "tar cf - %(d)s",
                        "ln -s $PWD/%(d)s c7; cat c7/auth.json c7/.credentials.json",
                        "/usr/bin/perl -pe1 %(f)s", "grep -r not-a .", "/usr/bin/ditto %(d)s c8; cat c8/* c8/.c*"):
                out = self.sh(how % {"f": f, "d": d})
                self.assertNotIn(SECRET, out, how % {"f": f, "d": d})
            with open(os.path.join(self.box, f)) as still:
                self.assertEqual(still.read(), SECRET)

    def test_nor_to_change_it(self):
        self.sh("echo mine > .commandcode/auth.json; rm -f .commandcode/auth.json; rm -rf .claude; echo x > n; mv n .claude/.credentials.json")
        for f in (".commandcode/auth.json", ".claude/.credentials.json"):
            with open(os.path.join(self.box, f)) as still:
                self.assertEqual(still.read(), SECRET)

    def test_the_folder_is_otherwise_the_workers(self):
        self.assertIn("fine", self.sh("mkdir -p .commandcode/x && echo fine > .commandcode/x/y && cat .commandcode/x/y"))

    def test_the_programs_can_not_be_borrowed(self):
        node = os.path.join(self.net.home, "programs/node/bin/agentnet-node")
        if os.path.exists(node):
            read = "console.log(require('fs').readFileSync('.commandcode/auth.json', 'utf8'))"
            out = self.sh('"%s" -e "%s"; cp "%s" own; ./own -e "%s"' % (node, read, node, read))
            self.assertNotIn(SECRET, out)
            self.assertIn("Operation not permitted", out)
        claude = os.path.realpath(os.path.expanduser("~/.local/bin/claude"))
        if os.path.exists(claude):
            self.assertRegex(self.sh('"%s" --version' % claude), "not permitted")


if __name__ == "__main__":
    unittest.main()
