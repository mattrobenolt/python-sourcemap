"""
sourcemap
~~~~~~~~~

:copyright: (c) 2013 by Matt Robenolt
:license: BSD-3-Clause AND Apache-2.0, see LICENSE and LICENSE.Apache.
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


_SOURCE_MAPPING_URL_PRAGMAS = ("//# sourceMappingURL=", "//@ sourceMappingURL=")


def discover(source: str) -> str | None:
    """Given a JavaScript file, find the sourceMappingURL line"""
    # Source maps are only going to exist at either the top or bottom of the document.
    # Technically, there isn't anything indicating *where* it should exist, so we
    # are generous and assume it's somewhere either in the first or last 5 lines.
    # If it's somewhere else in the document, you're probably doing it wrong.
    line_starts = []
    position = 0
    for _ in range(5):
        line_starts.append(position)
        newline = source.find("\n", position)
        if newline == -1:
            break
        position = newline + 1

    position = len(source)
    for _ in range(5):
        if position <= 0:
            break
        newline = source.rfind("\n", 0, position - 1)
        line_start = newline + 1
        line_starts.append(line_start)
        position = line_start
        if line_start == 0:
            break

    checked = set()
    for start in line_starts:
        if start in checked:
            continue
        checked.add(start)
        for pragma in _SOURCE_MAPPING_URL_PRAGMAS:
            if source.startswith(pragma, start):
                end = source.find("\n", start)
                if end == -1:
                    end = len(source)
                return source[start + len(pragma) : end].rstrip()
    # XXX: Return None or raise an exception?
    return None
