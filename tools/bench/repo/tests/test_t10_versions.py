import unittest

from tasks.t10_versions import compare_versions


class CompareVersions(unittest.TestCase):
    def test_values(self):
        cases = [("1.2.10", "1.2.9", 1), ("1.2", "1.2.0", 0), ("1.0", "1.0.1", -1),
                 ("2", "10", -1), ("01.2", "1.2", 0), ("3.0.0", "3", 0), ("0.9", "0.10", -1)]
        for a, b, want in cases:
            self.assertEqual(compare_versions(a, b), want, (a, b))

    def test_bad(self):
        for a in ("", "1..2", "1.2.", "1.a", "v1.2", ".1", "1.-2"):
            with self.assertRaises(ValueError, msg=a):
                compare_versions(a, "1")
            with self.assertRaises(ValueError, msg=a):
                compare_versions("1", a)


if __name__ == "__main__":
    unittest.main()
