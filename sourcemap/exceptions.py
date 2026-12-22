"""
sourcemap.exceptions
~~~~~~~~~~~~~~~~~~~~

:copyright: (c) 2013 by Matt Robenolt
:license: BSD-3-Clause AND Apache-2.0, see LICENSE and LICENSE.Apache.
"""


class SourceMapDecodeError(ValueError):
    """Raised when a source map cannot be decoded."""
