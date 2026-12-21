import unittest

from tasks.t07_intervals import merge_intervals


class MergeIntervals(unittest.TestCase):
    def test_merge(self):
        self.assertEqual(merge_intervals([(1, 3), (2, 6), (8, 10)]), [(1, 6), (8, 10)])
        self.assertEqual(merge_intervals([(1, 3), (3, 5)]), [(1, 5)])
        self.assertEqual(merge_intervals([(1, 2), (3, 4)]), [(1, 2), (3, 4)])
        self.assertEqual(merge_intervals([(5, 9), (1, 2), (2, 4)]), [(1, 4), (5, 9)])
        self.assertEqual(merge_intervals([(1, 10), (2, 3), (4, 5)]), [(1, 10)])
        self.assertEqual(merge_intervals([(4, 4)]), [(4, 4)])

    def test_empty(self):
        self.assertEqual(merge_intervals([]), [])

    def test_input_unchanged(self):
        given = [(3, 4), (1, 2)]
        merge_intervals(given)
        self.assertEqual(given, [(3, 4), (1, 2)])

    def test_bad(self):
        with self.assertRaises(ValueError):
            merge_intervals([(1, 2), (5, 4)])


if __name__ == "__main__":
    unittest.main()
