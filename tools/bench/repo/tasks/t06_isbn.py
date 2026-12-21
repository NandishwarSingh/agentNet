"""Task t06."""


def is_isbn10(s):
    """True if s is a valid ISBN-10, False otherwise. Never raises.

    Hyphens may appear anywhere and are ignored; nothing else (no spaces).
    What's left must be 10 characters: nine digits, then a digit or an
    uppercase X, which stands for 10. Valid when the sum of each value
    times its weight (10 for the first character down to 1 for the last)
    is divisible by 11.
    """
    raise NotImplementedError
