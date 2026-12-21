import unittest

from tasks.t08_bytes import human_bytes


class HumanBytes(unittest.TestCase):
    def test_values(self):
        cases = {0: "0 B", 1: "1 B", 1023: "1023 B", 1024: "1.0 KiB", 1100: "1.1 KiB",
                 1536: "1.5 KiB", 1048575: "1.0 MiB", 1048576: "1.0 MiB",
                 5 * 1024 ** 3: "5.0 GiB", 1024 ** 4 * 3 // 2: "1.5 TiB",
                 1024 ** 5: "1.0 PiB", 1024 ** 6: "1024.0 PiB"}
        for n, want in cases.items():
            self.assertEqual(human_bytes(n), want, n)

    def test_negative(self):
        with self.assertRaises(ValueError):
            human_bytes(-1)


if __name__ == "__main__":
    unittest.main()
