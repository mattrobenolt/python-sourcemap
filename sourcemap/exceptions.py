"""
sourcemap.exceptions
~~~~~~~~~~~~~~~~~~~~

:copyright: (c) 2013 by Matt Robenolt
:license: BSD, see LICENSE for more details.
"""


class SourceMapDecodeError(ValueError):
    """Raised when a source map cannot be decoded."""
