"""
sourcemap.decoder
~~~~~~~~~~~~~~~~~

Includes code derived from:
    https://github.com/martine/python-sourcemap
Original source copyright Evan Martin, licensed under the Apache License,
Version 2.0. See LICENSE.Apache and NOTICE.

:copyright: (c) 2013 by Matt Robenolt
:license: BSD-3-Clause AND Apache-2.0, see LICENSE and LICENSE.Apache.
"""

from __future__ import annotations

import json
import os
from typing import Any

from .exceptions import SourceMapDecodeError
from .objects import SourceMapIndex, Token

_native: Any = None
try:
    from . import _native as _native_module

    _native = _native_module
except ImportError:
    pass

__all__ = ("SourceMapDecoder",)


class SourceMapDecoder:
    def parse_vlq(self, segment: str) -> list[int]:
        """
        Parse a string of VLQ-encoded data.

        Returns:
          a list of integers.
        """

        values = []

        cur, shift = 0, 0
        for c in segment:
            val = B64[ord(c)]
            # Each character is 6 bits:
            # 5 of value and the high bit is the continuation.
            val, cont = val & 0b11111, val >> 5
            cur += val << shift
            shift += 5

            if not cont:
                # The low bit of the unpacked value is the sign.
                cur, sign = cur >> 1, cur & 1
                if sign:
                    cur = -cur
                values.append(cur)
                cur, shift = 0, 0

        if cur or shift:
            raise SourceMapDecodeError("leftover cur/shift in vlq decode")

        return values

    def decode(self, source: str) -> SourceMapIndex:
        """Decode a source map object into a SourceMapIndex.

        The index is keyed on (dst_line, dst_column) for lookups,
        and a per row index is kept to help calculate which Token to retrieve.

        For example:
            A minified source file has two rows and two tokens per row.

            # All parsed tokens
            tokens = [
                Token(dst_row=0, dst_col=0),
                Token(dst_row=0, dst_col=5),
                Token(dst_row=1, dst_col=0),
                Token(dst_row=1, dst_col=12),
            ]

            Two dimensional array of columns -> row
            rows = [
                [0, 5],
                [0, 12],
            ]

            Token lookup, based on location
            index = {
                (0, 0):  tokens[0],
                (0, 5):  tokens[1],
                (1, 0):  tokens[2],
                (1, 12): tokens[3],
            }

            To find the token at (1, 20):
              - Check if there's a direct hit on the index (1, 20) => False
              - Pull rows[1] => [0, 12]
              - bisect_right to find the closest match:
                  bisect_right([0, 12], 20) => 2
              - Fetch the column number before, since we want the column
                lte to the bisect_right: 2-1 => row[2-1] => 12
              - At this point, we know the token location, (1, 12)
              - Pull (1, 12) from index => tokens[3]

        Indexed source maps (maps with a `sections` field) are decoded into a
        single SourceMapIndex. The destination positions of each section are
        shifted by the section offset. The line offset applies to every token.
        The column offset applies only to tokens on the first line of a section.
        """
        # According to the spec (https://sourcemaps.info/spec.html),
        # a source map may be prepended with ")]}'" to cause a JavaScript error.
        # If the file starts with that string, ignore the entire first line.
        if source[:4] == ")]}'" or source[:3] == ")]}":
            source = source.split("\n", 1)[1]

        if _native is not None:
            try:
                native_index = _native.loads(source)
            except _native.JsonError as error:
                raise json.JSONDecodeError(str(error), source, 0) from None
            except _native.DecodeError as error:
                raise SourceMapDecodeError(str(error)) from None
            return SourceMapIndex._from_native(native_index)

        smap: dict[str, Any] = json.loads(source)
        return self._decode_map(smap)

    def _decode_map(self, smap: dict[str, Any]) -> SourceMapIndex:
        if "sections" in smap:
            return self._decode_index_map(smap)
        return self._decode_regular_map(smap)

    def _decode_regular_map(self, smap: dict[str, Any]) -> SourceMapIndex:
        sources: list[str | None] = list(smap["sources"])
        source_root: str | None = smap.get("sourceRoot")
        names: list[str] = list(map(str, smap.get("names", [])))
        mappings: str = smap["mappings"]

        if source_root is not None:
            sources = [
                os.path.join(source_root, source) if source is not None else None
                for source in sources
            ]

        # List of all tokens
        tokens: list[Token] = []

        # line_index is used to identify the closest column when looking up a token
        line_index: list[list[int]] = [[]]
        columns = line_index[0]

        # Translate the mappings to VLQ digits, with ',' and ';' as separators.
        # A trailing ',' finalizes the last segment.
        data = mappings.encode("ascii").translate(_VLQ_TRANSLATION) + b"\x40"

        dst_line = 0
        dst_col, src_id, src_line, src_col, name_id = 0, 0, 0, 0, 0
        first = second = third = fourth = fifth = 0
        field_count = 0
        value = shift = 0
        segment_present = False
        src: str | None = None
        name: str | None = None
        sources_len = len(sources)
        names_len = len(names)

        for char in data:
            if char < 64:
                # Each character is 6 bits:
                # 5 of value and the high bit is the continuation.
                segment_present = True
                value += (char & 31) << shift
                if char & 32:
                    shift += 5
                    continue

                # The low bit of the unpacked value is the sign.
                sign = value & 1
                value >>= 1
                if sign:
                    value = -value
                if field_count == 0:
                    first = value
                elif field_count == 1:
                    second = value
                elif field_count == 2:
                    third = value
                elif field_count == 3:
                    fourth = value
                elif field_count == 4:
                    fifth = value
                field_count += 1
                value = shift = 0
                continue

            if char != 64 and char != 65:
                raise SourceMapDecodeError("Invalid character in mappings")

            if segment_present:
                if value or shift:
                    raise SourceMapDecodeError("leftover cur/shift in vlq decode")
                dst_col += first
                src = None
                name = None
                if field_count > 1:
                    if field_count < 4:
                        raise SourceMapDecodeError(f"Invalid segment with {field_count} fields")
                    src_id += second
                    if not 0 <= src_id < sources_len:
                        raise SourceMapDecodeError(
                            f"Segment references source {src_id}; there are {sources_len} sources"
                        )
                    src = sources[src_id]
                    src_line += third
                    src_col += fourth
                    if field_count > 4:
                        name_id += fifth
                        if not 0 <= name_id < names_len:
                            raise SourceMapDecodeError(
                                f"Segment references name {name_id}; there are {names_len} names"
                            )
                        name = names[name_id]

                if dst_col < 0:
                    raise SourceMapDecodeError(
                        f"Segment has negative dst_col ({dst_col}), in file {src}"
                    )
                if src_line < 0:
                    raise SourceMapDecodeError(
                        f"Segment has negative src_line ({src_line}), in file {src}"
                    )
                if src_col < 0:
                    raise SourceMapDecodeError(
                        f"Segment has negative src_col ({src_col}), in file {src}"
                    )

                token = Token(dst_line, dst_col, src, src_line, src_col, name)
                tokens.append(token)

                # Insert into specific line index
                columns.append(dst_col)

                first = second = third = fourth = fifth = 0
                field_count = 0
                segment_present = False

            if char == 65:  # ';'
                dst_line += 1
                dst_col = 0
                columns = []
                line_index.append(columns)

        return SourceMapIndex(smap, tokens, line_index, sources=sources)

    def _decode_index_map(self, smap: dict[str, Any]) -> SourceMapIndex:
        sections = smap["sections"]
        if not isinstance(sections, list):
            raise SourceMapDecodeError("Sections must be a list")

        tokens: list[Token] = []
        line_index: list[list[int]] = []
        sources: list[str | None] = []
        previous_offset: tuple[int, int] | None = None

        for section_number, section in enumerate(sections):
            if not isinstance(section, dict):
                raise SourceMapDecodeError(f"Section {section_number} is not an object")

            offset = section.get("offset")
            if not isinstance(offset, dict):
                raise SourceMapDecodeError(f"Section {section_number} has no offset object")

            line_offset = offset.get("line")
            column_offset = offset.get("column")
            if not isinstance(line_offset, int) or not isinstance(column_offset, int):
                raise SourceMapDecodeError(f"Section {section_number} has a non-integer offset")
            if line_offset < 0 or column_offset < 0:
                raise SourceMapDecodeError(f"Section {section_number} has a negative offset")

            current_offset = (line_offset, column_offset)
            if previous_offset is not None and current_offset <= previous_offset:
                raise SourceMapDecodeError("Sections must be sorted by offset and must not overlap")
            if tokens and (tokens[-1].dst_line, tokens[-1].dst_col) >= current_offset:
                raise SourceMapDecodeError("Sections must not overlap")
            previous_offset = current_offset

            if "map" not in section:
                if "url" in section:
                    raise SourceMapDecodeError("Sections with a url are not supported")
                raise SourceMapDecodeError(f"Section {section_number} has no map object")

            map_data = section["map"]
            if not isinstance(map_data, dict):
                raise SourceMapDecodeError(f"Section {section_number} has no map object")

            section_index = self._decode_map(map_data)
            for source in section_index.sources:
                if source not in sources:
                    sources.append(source)

            needed_lines = line_offset + len(section_index.line_index)
            if needed_lines > len(line_index):
                line_index.extend([] for _ in range(needed_lines - len(line_index)))

            for token in section_index.tokens:
                dst_line = token.dst_line + line_offset
                dst_col = token.dst_col + (column_offset if token.dst_line == 0 else 0)
                new_token = Token(
                    dst_line, dst_col, token.src, token.src_line, token.src_col, token.name
                )
                tokens.append(new_token)
                line_index[dst_line].append(dst_col)

        return SourceMapIndex(smap, tokens, line_index, sources=sources)


_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

# Mapping of base64 letter -> integer value.
# This weird list is being allocated for faster lookups
B64 = [-1] * 123
for i, c in enumerate(_ALPHABET):
    B64[ord(c)] = i

# Translation table for the single-pass decoder.
# Base64 letters map to 0-63, ',' to 64, ';' to 65, and other bytes to 255.
_VLQ_TRANSLATION_ARRAY = bytearray([255]) * 256
for i, c in enumerate(_ALPHABET):
    _VLQ_TRANSLATION_ARRAY[ord(c)] = i
_VLQ_TRANSLATION_ARRAY[ord(",")] = 64
_VLQ_TRANSLATION_ARRAY[ord(";")] = 65
_VLQ_TRANSLATION = bytes(_VLQ_TRANSLATION_ARRAY)
