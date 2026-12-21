# One target per task; `make test` runs them all.
PY ?= python3
UNITTEST = $(PY) -B -m unittest

TASKS = t01 t02 t03 t04 t05 t06 t07 t08 t09 t10
.PHONY: test $(TASKS)
test: $(TASKS)

t01: ; $(UNITTEST) tests.test_t01_slugify
t02: ; $(UNITTEST) tests.test_t02_roman
t03: ; $(UNITTEST) tests.test_t03_duration
t04: ; $(UNITTEST) tests.test_t04_wrap
t05: ; $(UNITTEST) tests.test_t05_rle
t06: ; $(UNITTEST) tests.test_t06_isbn
t07: ; $(UNITTEST) tests.test_t07_intervals
t08: ; $(UNITTEST) tests.test_t08_bytes
t09: ; $(UNITTEST) tests.test_t09_query
t10: ; $(UNITTEST) tests.test_t10_versions
