"""Task t09."""


def parse_query(qs):
    """Parse a URL query string into a dict of lists.

    "a=1&b=2&a=3" -> {"a": ["1", "3"], "b": ["2"]}. A leading "?" is
    ignored. Pieces are split on "&" and empty pieces skipped. Each piece
    is split on its first "="; a piece without "=" has the value "". In
    keys and values, "+" is a space and %XX (two hex digits, either case)
    is a byte; the bytes are decoded as UTF-8. A bad % escape raises
    ValueError. Values for a repeated key keep their order. Don't use
    urllib or any other parsing library.
    """
    raise NotImplementedError
