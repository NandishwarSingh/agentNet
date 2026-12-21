"""Task t03."""

import re

PATTERN = re.compile(r"(?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s)?")


def parse_duration(s):
    """Parse a duration like "1h30m" into seconds."""
    m = PATTERN.fullmatch(s)
    if not s or m is None or not s.isascii():
        raise ValueError("not a duration: %r" % s)
    h, mi, sec = (int(g) if g else 0 for g in m.groups())
    return h * 3600 + mi * 60 + sec
