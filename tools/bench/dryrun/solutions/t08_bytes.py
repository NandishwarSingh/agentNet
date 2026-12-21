"""Task t08."""

UNITS = ["KiB", "MiB", "GiB", "TiB", "PiB"]


def human_bytes(n):
    """A byte count for people."""
    if n < 0:
        raise ValueError("negative byte count")
    if n < 1024:
        return "%d B" % n
    k = 0
    while k + 1 < len(UNITS) and n >= 1024 ** (k + 2):
        k += 1
    shown = "%.1f" % (n / 1024 ** (k + 1))
    if shown == "1024.0" and k + 1 < len(UNITS):
        k += 1
        shown = "%.1f" % (n / 1024 ** (k + 1))
    return shown + " " + UNITS[k]
