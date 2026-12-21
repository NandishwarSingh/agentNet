"""Task t05."""


def rle_encode(s):
    """Run-length encode s: "aaabcc" -> "3a1b2c", "" -> "".

    Every run is written as its length and then the character, even runs
    of one. s may not contain digits: ValueError if it does.
    """
    raise NotImplementedError


def rle_decode(s):
    """The reverse of rle_encode: "3a1b2c" -> "aaabcc", "12x" -> 12 x's.

    Each run is a count (one or more digits, at least 1) followed by one
    non-digit character. Anything else raises ValueError: a character with
    no count, a count with no character, or a count of 0.
    """
    raise NotImplementedError
