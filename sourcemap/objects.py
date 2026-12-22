"""
sourcemap.objects
~~~~~~~~~~~~~~~~~

:copyright: (c) 2013 by Matt Robenolt
:license: BSD-3-Clause AND Apache-2.0, see LICENSE and LICENSE.Apache.
"""

from __future__ import annotations

import json
from bisect import bisect_right
from collections.abc import Iterator
from typing import Any

_native: Any = None
try:
    from . import _native as _native_module

    _native = _native_module
except ImportError:
    pass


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

    _native: Any
    _raw: dict[str, Any] | None
    _tokens: list[Token] | None
    _line_index: list[list[int]] | None
    _sources: list[str | None] | None
    _index: dict[tuple[int, int], Token] | None
    _line_offsets: list[int]

    def __init__(
        self,
        raw: dict[str, Any],
        tokens: list[Token],
        line_index: list[list[int]],
        index: dict[tuple[int, int], Token] | None = None,
        sources: list[str | None] | None = None,
    ) -> None:
        self._native = None
        self._raw = raw
        self._tokens = tokens
        self._line_index = line_index
        self._index = index
        self._sources = sources or []
        self._line_offsets = []
        offset = 0
        for columns in line_index:
            self._line_offsets.append(offset)
            offset += len(columns)

    @classmethod
    def _from_native(cls, native: Any) -> SourceMapIndex:
        index = cls.__new__(cls)
        index._native = native
        index._raw = None
        index._tokens = None
        index._line_index = None
        index._sources = None
        index._index = None
        index._line_offsets = []
        return index

    @property
    def raw(self) -> dict[str, Any]:
        if self._raw is None:
            self._raw = json.loads(self._native.raw())
        return self._raw

    @raw.setter
    def raw(self, value: dict[str, Any]) -> None:
        self._raw = value

    @property
    def tokens(self) -> list[Token]:
        if self._tokens is None:
            native = self._native
            self._tokens = [native.token(i) for i in range(len(native))]
        return self._tokens

    @tokens.setter
    def tokens(self, value: list[Token]) -> None:
        self._tokens = value

    @property
    def line_index(self) -> list[list[int]]:
        if self._line_index is None:
            self._line_index = self._native.line_index()
        return self._line_index

    @line_index.setter
    def line_index(self, value: list[list[int]]) -> None:
        self._line_index = value

    @property
    def sources(self) -> list[str | None]:
        if self._sources is None:
            self._sources = self._native.sources()
        return self._sources

    @sources.setter
    def sources(self, value: list[str | None]) -> None:
        self._sources = value

    @property
    def index(self) -> dict[tuple[int, int], Token]:
        if self._index is None:
            index: dict[tuple[int, int], Token] = {}
            if self._native is None:
                for line, columns in enumerate(self.line_index):
                    base = self._line_offsets[line]
                    for position, column in enumerate(columns):
                        index[(line, column)] = self.tokens[base + position]
            else:
                for token in self.tokens:
                    index[(token.dst_line, token.dst_col)] = token
            self._index = index
        return self._index

    @index.setter
    def index(self, value: dict[tuple[int, int], Token]) -> None:
        self._index = value

    def lookup(self, line: int, column: int) -> Token:
        native = self._native
        if native is not None:
            return native.lookup(line, column)
        columns = self.line_index[line]
        i = bisect_right(columns, column)
        if not i:
            raise IndexError
        return self.tokens[self._line_offsets[line] + i - 1]

    def __getitem__(self, item: int | slice) -> Token | list[Token]:
        native = self._native
        if native is not None and self._tokens is None:
            if isinstance(item, slice):
                return self.tokens[item]
            length = len(native)
            position = item + length if item < 0 else item
            if not 0 <= position < length:
                raise IndexError("token index out of range")
            return native.token(position)
        return self.tokens[item]

    def __iter__(self) -> Iterator[Token]:
        native = self._native
        if native is not None and self._tokens is None:
            return self._iter_native(native)
        return iter(self.tokens)

    def _iter_native(self, native: Any) -> Iterator[Token]:
        for position in range(len(native)):
            yield native.token(position)

    def __len__(self) -> int:
        native = self._native
        if native is not None and self._tokens is None:
            return len(native)
        return len(self.tokens)

    def __repr__(self) -> str:
        return f"<SourceMapIndex: {', '.join(map(str, self.sources))}>"


if _native is not None:
    globals()["Token"] = _native.Token
