import unittest

from tasks.t05_rle import rle_decode, rle_encode


class Rle(unittest.TestCase):
    def test_encode(self):
        self.assertEqual(rle_encode("aaabcc"), "3a1b2c")
        self.assertEqual(rle_encode(""), "")
        self.assertEqual(rle_encode("wwwwwwwwwwwwb"), "12w1b")
        self.assertEqual(rle_encode("abab"), "1a1b1a1b")

    def test_decode(self):
        self.assertEqual(rle_decode("3a1b2c"), "aaabcc")
        self.assertEqual(rle_decode("12x"), "x" * 12)
        self.assertEqual(rle_decode(""), "")

    def test_round_trip(self):
        for s in ("hello  world", "  ", "x", "zzzzzzzzzzzzzzzzzzzzzzzzz?"):
            self.assertEqual(rle_decode(rle_encode(s)), s)

    def test_bad(self):
        with self.assertRaises(ValueError):
            rle_encode("a1")
        for s in ("a", "3", "0a", "3a2"):
            with self.assertRaises(ValueError, msg=s):
                rle_decode(s)


if __name__ == "__main__":
    unittest.main()
