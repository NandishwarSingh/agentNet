"""Task t08."""


def human_bytes(n):
    """A byte count for people: 0 -> "0 B", 1536 -> "1.5 KiB".

    Below 1024 it's the number and " B". Otherwise use the largest of KiB,
    MiB, GiB, TiB, PiB (powers of 1024) that is at most n, with one
    decimal. If rounding to one decimal would show 1024.0, use the next
    unit up instead (1048575 is "1.0 MiB"), except that PiB is the largest
    unit. Negative n raises ValueError.
    """
    raise NotImplementedError
