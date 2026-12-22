import unittest

import sourcemap


class DiscoverTestCase(unittest.TestCase):
    def test_finds_sourcemap(self):
        fixture = """
hey
this is some code
it's really awesome
//@ sourceMappingURL=file.js
"""
        self.assertFoundSourcemap(fixture, "file.js")

    def test_finds_sourcemap_alt(self):
        fixture = """
hey
this is some code
it's really awesome
//# sourceMappingURL=file.js
"""
        self.assertFoundSourcemap(fixture, "file.js")

    def test_finds_sourcemap_on_first_line_of_long_file(self):
        lines = ["var x = 1;"] * 20
        lines[0] = "//# sourceMappingURL=first.js.map"
        self.assertFoundSourcemap("\n".join(lines), "first.js.map")

    def test_finds_sourcemap_on_last_line_of_long_file(self):
        lines = ["var x = 1;"] * 20
        lines[-1] = "//# sourceMappingURL=last.js.map"
        self.assertFoundSourcemap("\n".join(lines), "last.js.map")

    def test_ignores_sourcemap_in_middle_of_long_file(self):
        lines = ["var x = 1;"] * 20
        lines[10] = "//# sourceMappingURL=middle.js.map"
        self.assertNotFoundSourcemap("\n".join(lines))

    def test_doesnt_find_sourcemap(self):
        fixture = """
there
is no sourcemap
here
"""
        self.assertNotFoundSourcemap(fixture)

    def assertNotFoundSourcemap(self, fixture):
        self.assertIsNone(sourcemap.discover(fixture))

    def assertFoundSourcemap(self, fixture, expected):
        self.assertEqual(sourcemap.discover(fixture), expected)
