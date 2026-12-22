import unittest

import sourcemap
from sourcemap import SourceMapDecodeError


class NativeParityTestCase(unittest.TestCase):
    def test_native_matches_python(self):
        from sourcemap import decoder

        if decoder._native is None:
            self.skipTest("native extension not available")

        sources = [
            '{"version": 3, "sourceRoot": "src", "sources": ["a.js"], "names": ["x"], "mappings": "AAAAA,KAAA"}',
            '{"version": 3, "sections": [{"offset": {"line": 0, "column": 0}, "map": {"version": 3, "sources": ["a.js"], "names": ["n"], "mappings": "AAAAA"}}]}',
        ]

        def snapshot(index):
            return (
                [(t.dst_line, t.dst_col, t.src, t.src_line, t.src_col, t.name) for t in index],
                index.sources,
                index.line_index,
                len(index),
                index.raw,
            )

        for source in sources:
            native_index = sourcemap.loads(source)
            native_module = decoder._native
            decoder._native = None
            try:
                python_index = sourcemap.loads(source)
            finally:
                decoder._native = native_module
            self.assertEqual(snapshot(native_index), snapshot(python_index))


class DecoderTestCase(unittest.TestCase):
    def test_missing_names(self):
        source_map = '{"version": 3, "sources": ["a.js"], "mappings": ""}'
        index = sourcemap.loads(source_map)
        self.assertEqual(index.tokens, [])

        source_map = '{"version": 3, "sources": ["a.js"], "mappings": "AAAA"}'
        index = sourcemap.loads(source_map)
        self.assertEqual(len(index), 1)
        self.assertEqual(index.lookup(0, 0).src, "a.js")

    def test_index_property(self):
        index = sourcemap.loads('{"version": 3, "sources": ["a.js"], "mappings": "AAAA,KAAA"}')
        self.assertEqual(index.index[(0, 5)], index.lookup(0, 5))

    def test_negative_offset_raises_decode_error(self):
        source_map = '{"version": 3, "sources": [], "names": [], "mappings": "D"}'
        with self.assertRaises(SourceMapDecodeError):
            sourcemap.loads(source_map)
