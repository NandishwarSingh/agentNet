"""Task t06."""


def is_isbn10(s):
    """True if s is a valid ISBN-10."""
    chars = s.replace("-", "")
    if len(chars) != 10:
        return False
    total = 0
    for i, c in enumerate(chars):
        if c in "0123456789":
            value = int(c)
        elif c == "X" and i == 9:
            value = 10
        else:
            return False
        total += (10 - i) * value
    return total % 11 == 0
