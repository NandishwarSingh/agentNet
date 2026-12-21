import unittest

from tasks.t01_slugify import slugify


class Slugify(unittest.TestCase):
    def test_words(self):
        self.assertEqual(slugify("Hello, World!"), "hello-world")
        self.assertEqual(slugify("A1 B2"), "a1-b2")

    def test_runs_and_ends(self):
        self.assertEqual(slugify("  many   spaces  "), "many-spaces")
        self.assertEqual(slugify("snake_case_name"), "snake-case-name")
        self.assertEqual(slugify("already-a-slug"), "already-a-slug")
        self.assertEqual(slugify("--x--"), "x")

    def test_non_ascii_is_a_separator(self):
        self.assertEqual(slugify("Crème brûlée"), "cr-me-br-l-e")
        self.assertEqual(slugify("\u212aelvin"), "elvin")  # the Kelvin sign lowercases to an ASCII k

    def test_nothing_left(self):
        self.assertEqual(slugify(""), "")
        self.assertEqual(slugify("---"), "")
        self.assertEqual(slugify("!?"), "")


if __name__ == "__main__":
    unittest.main()
