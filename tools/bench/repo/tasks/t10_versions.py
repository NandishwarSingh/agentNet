"""Task t10."""


def compare_versions(a, b):
    """Compare dotted version numbers: -1 if a < b, 0 if equal, 1 if a > b.

    Versions are whole numbers separated by dots, like "1.2.10", compared
    part by part as numbers ("1.2.10" is newer than "1.2.9"). Missing parts
    count as 0, so "1.2" equals "1.2.0". An empty version, an empty part
    ("1..2", "1.2.") or anything that isn't a digit (including a leading
    "v") raises ValueError.
    """
    raise NotImplementedError
