"""
sourcemap
~~~~~~~~~

:copyright: (c) 2013 by Matt Robenolt
:license: BSD, see LICENSE for more details.
"""

from __future__ import annotations

from importlib.metadata import PackageNotFoundError, version
from typing import IO

from .decoder import SourceMapDecoder
from .exceptions import SourceMapDecodeError
from .objects import SourceMapIndex

__all__ = [
    "SourceMapDecodeError",
    "SourceMapDecoder",
    "SourceMapIndex",
    "discover",
    "load",
    "loads",
]

try:
    __version__ = version("sourcemap")
except PackageNotFoundError:
    __version__ = "dev"


def load(fp: IO[str], cls: type[SourceMapDecoder] | None = None) -> SourceMapIndex:
    """Parse a sourcemap from a file-like object"""
    return loads(fp.read(), cls)


def loads(source: str, cls: type[SourceMapDecoder] | None = None) -> SourceMapIndex:
    """Parse a sourcemap from a string"""
    cls = cls or SourceMapDecoder
    return cls().decode(source)


def discover(source: str) -> str | None:
    """Given a JavaScript file, find the sourceMappingURL line"""
    lines = source.splitlines()
    # Source maps are only going to exist at either the top or bottom of the document.
    # Technically, there isn't anything indicating *where* it should exist, so we
    # are generous and assume it's somewhere either in the first or last 5 lines.
    # If it's somewhere else in the document, you're probably doing it wrong.
    if len(lines) > 10:
        possibilities = lines[:5] + lines[-5:]
    else:
        possibilities = lines

    for line in set(possibilities):
        pragma = line[:21]
        if pragma == "//# sourceMappingURL=" or pragma == "//@ sourceMappingURL=":
            # We want everything AFTER the pragma, which is 21 chars long
            return line[21:].rstrip()
    # XXX: Return None or raise an exception?
    return None
