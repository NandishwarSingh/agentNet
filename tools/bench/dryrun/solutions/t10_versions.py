"""Task t10."""


def parts(v):
    pieces = v.split(".")
    for p in pieces:
        if not p or not (p.isascii() and p.isdigit()):
            raise ValueError("not a version: %r" % v)
    return [int(p) for p in pieces]


def compare_versions(a, b):
    """Compare dotted version numbers."""
    pa, pb = parts(a), parts(b)
    size = max(len(pa), len(pb))
    pa += [0] * (size - len(pa))
    pb += [0] * (size - len(pb))
    return (pa > pb) - (pa < pb)
