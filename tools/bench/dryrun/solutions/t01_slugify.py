"""Task t01."""


def slugify(text):
    """Turn text into a URL slug (see the task's tests)."""
    out = []
    gap = False
    for c in text:
        # check before lowercasing: the Kelvin sign lowercases to ASCII k
        if c.isascii() and c.isalnum():
            if gap and out:
                out.append("-")
            out.append(c.lower())
            gap = False
        else:
            gap = True
    return "".join(out)
