import unittest

from tasks.t06_isbn import is_isbn10


class Isbn10(unittest.TestCase):
    def test_valid(self):
        for s in ("0306406152", "0-306-40615-2", "080442957X", "0-8044-2957-X", "--0306406152"):
            self.assertIs(is_isbn10(s), True, s)

    def test_invalid(self):
        for s in ("0306406153", "080442957x", "12345", "0-306-40615-22", "", "X123456789",
                  "0 306 40615 2", "03064061X2", "abcdefghij"):
            self.assertIs(is_isbn10(s), False, s)


if __name__ == "__main__":
    unittest.main()
