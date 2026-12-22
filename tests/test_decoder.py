import unittest

import sourcemap
from sourcemap import SourceMapDecodeError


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
