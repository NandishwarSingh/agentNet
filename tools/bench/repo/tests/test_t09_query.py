import unittest

from tasks.t09_query import parse_query


class ParseQuery(unittest.TestCase):
    def test_values(self):
        self.assertEqual(parse_query("a=1&b=2&a=3"), {"a": ["1", "3"], "b": ["2"]})
        self.assertEqual(parse_query("?x=1"), {"x": ["1"]})
        self.assertEqual(parse_query("flag"), {"flag": [""]})
        self.assertEqual(parse_query("a=1&&b="), {"a": ["1"], "b": [""]})
        self.assertEqual(parse_query("eq=a=b"), {"eq": ["a=b"]})

    def test_decoding(self):
        self.assertEqual(parse_query("q=caf%C3%A9+au+lait"), {"q": ["café au lait"]})
        self.assertEqual(parse_query("k%20ey=%2b%2B"), {"k ey": ["++"]})

    def test_empty(self):
        self.assertEqual(parse_query(""), {})
        self.assertEqual(parse_query("?"), {})

    def test_bad_escape(self):
        for s in ("%zz=1", "a=%4", "a=%"):
            with self.assertRaises(ValueError, msg=s):
                parse_query(s)


if __name__ == "__main__":
    unittest.main()
