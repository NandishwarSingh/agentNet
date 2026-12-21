import unittest

from tasks.t04_wrap import wrap


class Wrap(unittest.TestCase):
    def test_greedy(self):
        self.assertEqual(wrap("the quick brown fox", 10), ["the quick", "brown fox"])
        self.assertEqual(wrap("one two three", 7), ["one two", "three"])
        self.assertEqual(wrap("abc def", 7), ["abc def"])
        self.assertEqual(wrap("a b c", 1), ["a", "b", "c"])

    def test_long_word(self):
        self.assertEqual(wrap("supercalifragilistic is long", 5), ["supercalifragilistic", "is", "long"])

    def test_whitespace(self):
        self.assertEqual(wrap("  spaced \t out\n here ", 20), ["spaced out here"])
        self.assertEqual(wrap("", 5), [])
        self.assertEqual(wrap("   ", 5), [])

    def test_bad_width(self):
        with self.assertRaises(ValueError):
            wrap("x", 0)


if __name__ == "__main__":
    unittest.main()
