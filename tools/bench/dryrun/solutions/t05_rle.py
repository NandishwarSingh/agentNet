"""Task t05."""


def rle_encode(s):
    """Run-length encode s."""
    if any(c.isdigit() for c in s):
        raise ValueError("can't encode digits")
    out = []
    i = 0
    while i < len(s):
        j = i
        while j < len(s) and s[j] == s[i]:
            j += 1
        out.append(str(j - i) + s[i])
        i = j
    return "".join(out)


def rle_decode(s):
    """The reverse of rle_encode."""
    out = []
    count = ""
    for c in s:
        if c.isdigit():
            count += c
            continue
        if not count or int(count) == 0:
            raise ValueError("bad run before %r" % c)
        out.append(c * int(count))
        count = ""
    if count:
        raise ValueError("a count with no character")
    return "".join(out)
