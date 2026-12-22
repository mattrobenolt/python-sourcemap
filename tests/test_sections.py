import json
import unittest

import sourcemap
from sourcemap import SourceMapDecodeError


class IndexMapTestCase(unittest.TestCase):
    def test_section_offsets(self):
        index_map = {
            "version": 3,
            "sections": [
                {
                    "offset": {"line": 0, "column": 0},
                    "map": {
                        "version": 3,
                        "sources": ["a.js"],
                        "mappings": "AAAA,KAAA",
                    },
                },
                {
                    "offset": {"line": 1, "column": 0},
                    "map": {
                        "version": 3,
                        "sources": ["b.js"],
                        "mappings": "AAAA",
                    },
                },
                {
                    "offset": {"line": 1, "column": 4},
                    "map": {
                        "version": 3,
                        "sources": ["c.js"],
                        "mappings": "AAAA,KAAA;AAAA,KAAA",
                    },
                },
            ],
        }

        index = sourcemap.loads(json.dumps(index_map))

        self.assertEqual(index.raw, index_map)
        self.assertEqual(index.sources, ["a.js", "b.js", "c.js"])
        self.assertEqual(len(index), 7)

        expected = [
            (0, 0, "a.js"),
            (0, 5, "a.js"),
            (1, 0, "b.js"),
            (1, 4, "c.js"),
            (1, 9, "c.js"),
            (2, 0, "c.js"),
            (2, 5, "c.js"),
        ]
        actual = [(t.dst_line, t.dst_col, t.src) for t in index]
        self.assertEqual(actual, expected)

        self.assertEqual(index.lookup(0, 0).src, "a.js")
        self.assertEqual(index.lookup(1, 2).src, "b.js")
        self.assertEqual(index.lookup(1, 6).dst_col, 4)
        self.assertEqual(index.lookup(1, 6).src, "c.js")
        self.assertEqual(index.lookup(2, 100).dst_col, 5)
        self.assertEqual(index.lookup(2, 100).src, "c.js")

    def test_duplicate_sources_are_combined(self):
        section = {
            "offset": {"line": 0, "column": 0},
            "map": {"version": 3, "sources": ["a.js"], "mappings": "AAAA"},
        }
        index_map = {
            "version": 3,
            "sections": [
                section,
                {
                    "offset": {"line": 1, "column": 0},
                    "map": {"version": 3, "sources": ["a.js", "b.js"], "mappings": "AAAA"},
                },
            ],
        }

        index = sourcemap.loads(json.dumps(index_map))

        self.assertEqual(index.sources, ["a.js", "b.js"])

    def test_empty_sections(self):
        index = sourcemap.loads('{"version": 3, "sections": []}')

        self.assertEqual(index.tokens, [])
        self.assertEqual(index.sources, [])

    def test_url_section_raises(self):
        index_map = {
            "version": 3,
            "sections": [
                {
                    "offset": {"line": 0, "column": 0},
                    "url": "a.map",
                }
            ],
        }

        with self.assertRaises(SourceMapDecodeError):
            sourcemap.loads(json.dumps(index_map))

    def test_unsorted_sections_raise(self):
        section_map = {"version": 3, "sources": ["a.js"], "mappings": "AAAA"}
        index_map = {
            "version": 3,
            "sections": [
                {"offset": {"line": 1, "column": 0}, "map": section_map},
                {"offset": {"line": 0, "column": 0}, "map": section_map},
            ],
        }

        with self.assertRaises(SourceMapDecodeError):
            sourcemap.loads(json.dumps(index_map))

    def test_overlapping_sections_raise(self):
        index_map = {
            "version": 3,
            "sections": [
                {
                    "offset": {"line": 0, "column": 0},
                    "map": {
                        "version": 3,
                        "sources": ["a.js"],
                        "mappings": "AAAA;AAAA",
                    },
                },
                {
                    "offset": {"line": 1, "column": 0},
                    "map": {
                        "version": 3,
                        "sources": ["b.js"],
                        "mappings": "AAAA",
                    },
                },
            ],
        }

        with self.assertRaises(SourceMapDecodeError):
            sourcemap.loads(json.dumps(index_map))

    def test_negative_offset_raises(self):
        index_map = {
            "version": 3,
            "sections": [
                {
                    "offset": {"line": 0, "column": -1},
                    "map": {"version": 3, "sources": ["a.js"], "mappings": "AAAA"},
                }
            ],
        }

        with self.assertRaises(SourceMapDecodeError):
            sourcemap.loads(json.dumps(index_map))
