import unittest

from tasks.t03_duration import parse_duration


class ParseDuration(unittest.TestCase):
    def test_values(self):
        cases = {"1h": 3600, "1h30m": 5400, "45s": 45, "2h5s": 7205, "0s": 0,
                 "10m0s": 600, "100h": 360000, "1h1m1s": 3661}
        for s, want in cases.items():
            self.assertEqual(parse_duration(s), want, s)

    def test_bad(self):
        for s in ("", "1d", "30m1h", "1m2m", "h", "1h 30m", "1.5h", "-1h", "5", " 5s"):
            with self.assertRaises(ValueError, msg=s):
                parse_duration(s)


if __name__ == "__main__":
    unittest.main()
