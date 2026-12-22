"""
sourcemap.decoder
~~~~~~~~~~~~~~~~~

Includes source from:
    https://github.com/martine/python-sourcemap
Original source under Apache license, see:
    https://github.com/martine/python-sourcemap/blob/master/COPYING

:copyright: (c) 2013 by Matt Robenolt
:license: BSD, see LICENSE for more details.
"""

from __future__ import annotations

import json
import os
from typing import Any

from .exceptions import SourceMapDecodeError
from .objects import SourceMapIndex, Token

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

        smap: dict[str, Any] = json.loads(source)
        return self._decode_map(smap)

    def _decode_map(self, smap: dict[str, Any]) -> SourceMapIndex:
        if "sections" in smap:
            return self._decode_index_map(smap)
        return self._decode_regular_map(smap)

    def _decode_regular_map(self, smap: dict[str, Any]) -> SourceMapIndex:
        sources: list[str] = list(smap["sources"])
        source_root: str | None = smap.get("sourceRoot")
        names: list[str] = list(map(str, smap.get("names", [])))
        mappings: str = smap["mappings"]
        lines = mappings.split(";")

        if source_root is not None:
            sources = [os.path.join(source_root, source) for source in sources]

        # List of all tokens
        tokens: list[Token] = []

        # line_index is used to identify the closest column when looking up a token
        line_index: list[list[int]] = []

        # Main index of all tokens
        # The index is keyed on (line, column)
        index: dict[tuple[int, int], Token] = {}

        dst_col, src_id, src_line, src_col, name_id = 0, 0, 0, 0, 0
        for dst_line, line in enumerate(lines):
            # Create list for columns in index
            line_index.append([])

            segments = line.split(",")
            dst_col = 0
            for segment in segments:
                if not segment:
                    continue
                parse = self.parse_vlq(segment)
                dst_col += parse[0]

                src: str | None = None
                name: str | None = None
                if len(parse) > 1:
                    try:
                        src_id += parse[1]
                        if not 0 <= src_id < len(sources):
                            raise SourceMapDecodeError(
                                f"Segment {segment} references source {src_id}; "
                                f"there are {len(sources)} sources"
                            )

                        src = sources[src_id]
                        src_line += parse[2]
                        src_col += parse[3]

                        if len(parse) > 4:
                            name_id += parse[4]
                            if not 0 <= name_id < len(names):
                                raise SourceMapDecodeError(
                                    f"Segment {segment} references name {name_id}; "
                                    f"there are {len(names)} names"
                                )

                            name = names[name_id]
                    except IndexError:
                        raise SourceMapDecodeError(
                            f"Invalid segment {segment}, parsed as {parse!r}"
                        )

                for key, value in (
                    ("dst_line", dst_line),
                    ("dst_col", dst_col),
                    ("src_line", src_line),
                    ("src_col", src_col),
                ):
                    if value < 0:
                        raise SourceMapDecodeError(
                            f"Segment {segment} has negative {key} ({value}), in file {src}"
                        )

                token = Token(dst_line, dst_col, src, src_line, src_col, name)
                tokens.append(token)

                # Insert into main index
                index[(dst_line, dst_col)] = token

                # Insert into specific line index
                line_index[dst_line].append(dst_col)

        return SourceMapIndex(smap, tokens, line_index, index, sources)

    def _decode_index_map(self, smap: dict[str, Any]) -> SourceMapIndex:
        sections = smap["sections"]
        if not isinstance(sections, list):
            raise SourceMapDecodeError("Sections must be a list")

        tokens: list[Token] = []
        line_index: list[list[int]] = []
        index: dict[tuple[int, int], Token] = {}
        sources: list[str] = []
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
                index[(dst_line, dst_col)] = new_token
                line_index[dst_line].append(dst_col)

        return SourceMapIndex(smap, tokens, line_index, index, sources)


# Mapping of base64 letter -> integer value.
# This weird list is being allocated for faster lookups
B64 = [-1] * 123
for i, c in enumerate("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"):
    B64[ord(c)] = i
