import unittest

import sourcemap
from sourcemap import SourceMapDecodeError


class DecoderTestCase(unittest.TestCase):
    def test_negative_offset_raises_decode_error(self):
        source_map = '{"version": 3, "sources": [], "names": [], "mappings": "D"}'
        with self.assertRaises(SourceMapDecodeError):
            sourcemap.loads(source_map)
