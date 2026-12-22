"""
sourcemap.objects
~~~~~~~~~~~~~~~~~

:copyright: (c) 2013 by Matt Robenolt
:license: BSD, see LICENSE for more details.
"""

from __future__ import annotations

from bisect import bisect_right
from collections.abc import Iterator
from typing import Any


class Token:
    """A Token represents one JavaScript symbol.

    Each token holds a reference to:
        Original line number: dst_line
        Original column number: dst_col
        Source file name: src
        Source line number: src_line
        Source column number: src_col
        Name of the token: name
    """

    __slots__ = ["dst_col", "dst_line", "name", "src", "src_col", "src_line"]

    dst_line: int
    dst_col: int
    src: str | None
    src_line: int
    src_col: int
    name: str | None

    def __init__(
        self,
        dst_line: int = 0,
        dst_col: int = 0,
        src: str | None = "",
        src_line: int = 0,
        src_col: int = 0,
        name: str | None = None,
    ) -> None:
        self.dst_line = dst_line
        self.dst_col = dst_col
        self.src = src
        self.src_line = src_line
        self.src_col = src_col
        self.name = name

    def __str__(self) -> str:
        return str(self.name)

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Token):
            return NotImplemented
        for key in self.__slots__:
            if getattr(self, key) != getattr(other, key):
                return False
        return True

    def __repr__(self) -> str:
        return (
            f"<Token: src={self.src!r} dst_line={self.dst_line} dst_col={self.dst_col} "
            f"src_line={self.src_line} src_col={self.src_col} name={self.name!r}>"
        )


class SourceMapIndex:
    """The indexed sourcemap containing all the Tokens
    and precomputed indexes for searching."""

    def __init__(
        self,
        raw: dict[str, Any],
        tokens: list[Token],
        line_index: list[list[int]],
        index: dict[tuple[int, int], Token] | None = None,
        sources: list[str] | None = None,
    ) -> None:
        self.raw = raw
        self.tokens = tokens
        self.line_index = line_index
        self._index = index
        self.sources = sources or []
        self._line_offsets: list[int] = []
        offset = 0
        for columns in line_index:
            self._line_offsets.append(offset)
            offset += len(columns)

    @property
    def index(self) -> dict[tuple[int, int], Token]:
        if self._index is None:
            index = {}
            for line, columns in enumerate(self.line_index):
                base = self._line_offsets[line]
                for position, column in enumerate(columns):
                    index[(line, column)] = self.tokens[base + position]
            self._index = index
        return self._index

    @index.setter
    def index(self, value: dict[tuple[int, int], Token] | None) -> None:
        self._index = value

    def lookup(self, line: int, column: int) -> Token:
        # Figure out which line to search through
        columns = self.line_index[line]
        # Find the closest column token
        i = bisect_right(columns, column)
        if not i:
            # You're gonna have a bad time
            raise IndexError
        # Return the token at that column on this line
        return self.tokens[self._line_offsets[line] + i - 1]

    def __getitem__(self, item: int) -> Token:
        return self.tokens[item]

    def __iter__(self) -> Iterator[Token]:
        return iter(self.tokens)

    def __len__(self) -> int:
        return len(self.tokens)

    def __repr__(self) -> str:
        return f"<SourceMapIndex: {', '.join(map(str, self.sources))}>"
