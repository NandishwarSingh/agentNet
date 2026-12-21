"""Task t09."""

HEX = "0123456789abcdefABCDEF"


def unquote(s):
    out = bytearray()
    i = 0
    while i < len(s):
        c = s[i]
        if c == "+":
            out.append(32)
            i += 1
        elif c == "%":
            pair = s[i + 1:i + 3]
            if len(pair) != 2 or any(h not in HEX for h in pair):
                raise ValueError("bad escape at %d" % i)
            out.append(int(pair, 16))
            i += 3
        else:
            out.extend(c.encode("utf-8"))
            i += 1
    return out.decode("utf-8")


def parse_query(qs):
    """Parse a URL query string into a dict of lists."""
    if qs.startswith("?"):
        qs = qs[1:]
    result = {}
    for piece in qs.split("&"):
        if not piece:
            continue
        key, _, value = piece.partition("=")
        result.setdefault(unquote(key), []).append(unquote(value))
    return result
