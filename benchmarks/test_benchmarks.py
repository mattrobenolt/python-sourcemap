import json
import random
from pathlib import Path

import pytest

import sourcemap

FIXTURES = Path(__file__).resolve().parent.parent / "tests" / "fixtures"
JQUERY_MAP = (FIXTURES / "jquery.min.map").read_text(encoding="utf-8")
JQUERY_MIN = (FIXTURES / "jquery.min.js").read_text(encoding="utf-8")


def _make_synthetic_map(lines=20000, segments=8):
    line = "AAAA" + ",KAAA" * (segments - 1)
    return json.dumps(
        {
            "version": 3,
            "sources": ["big.js"],
            "names": [],
            "mappings": ";".join([line] * lines),
        }
    )


SYNTHETIC_MAP = _make_synthetic_map()
SYNTHETIC_TOKENS = 20000 * 8
BIG_JS = ("console.log('x');\n" * 100000) + "//# sourceMappingURL=big.js.map\n"


@pytest.fixture(scope="session")
def jquery_index():
    return sourcemap.loads(JQUERY_MAP)


@pytest.fixture(scope="session")
def lookup_queries(jquery_index):
    rng = random.Random(0)
    tokens = list(jquery_index)
    hits = [(token.dst_line, token.dst_col) for token in tokens[:1000]]

    lines = [(line, columns) for line, columns in enumerate(jquery_index.line_index) if columns]
    arbitrary = []
    for _ in range(1000):
        line, columns = rng.choice(lines)
        arbitrary.append((line, columns[-1] + 10))

    return hits, arbitrary


def _run_lookups(index, queries):
    for line, column in queries:
        index.lookup(line, column)


def test_decode_jquery(benchmark):
    index = benchmark(sourcemap.loads, JQUERY_MAP)
    assert len(index) == 18385


def test_decode_synthetic(benchmark):
    index = benchmark(sourcemap.loads, SYNTHETIC_MAP)
    assert len(index) == SYNTHETIC_TOKENS


def test_lookup_exact(benchmark, jquery_index, lookup_queries):
    hits, _ = lookup_queries
    benchmark(_run_lookups, jquery_index, hits)


def test_lookup_arbitrary_column(benchmark, jquery_index, lookup_queries):
    _, arbitrary = lookup_queries
    benchmark(_run_lookups, jquery_index, arbitrary)


def test_discover_jquery(benchmark):
    assert benchmark(sourcemap.discover, JQUERY_MIN) == "jquery.min.map"


def test_discover_large(benchmark):
    assert benchmark(sourcemap.discover, BIG_JS) == "big.js.map"
