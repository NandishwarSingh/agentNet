"""Task t03."""


def parse_duration(s):
    """Parse a duration like "1h30m" or "45s" into whole seconds.

    One or more parts, each a whole number followed by a unit: h, m or s.
    Units come in that order (h before m before s) and each at most once.
    No spaces, signs or decimals. Anything else raises ValueError,
    including the empty string.
    """
    raise NotImplementedError
