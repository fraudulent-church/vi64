#!/usr/bin/env python3
# vi64 - a vi-style screen editor for the Commodore 64, with SLICE and SPLICE
# Copyright (C) 2026  The vi64 authors
# SPDX-License-Identifier: GPL-3.0-or-later
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program (the file COPYING).  If not, see
# <https://www.gnu.org/licenses/>.

"""asmfmt - line up the trailing comments of the 6502 sources.

A comment after code starts in column 32 (counting from 0), or one space
after the code if the code is longer. Trailing spaces go. Only
whitespace changes, so the program assembles to the same bytes.

Usage: asmfmt.py file.asm ...      rewrite the files
       asmfmt.py --check file ...  only report files that need it (exit 1)
"""
import sys

COMMENT_COLUMN = 32


def split_line(line):
    """-> (code, comment) with ';' inside quotes kept in the code"""
    quote = None
    for i, ch in enumerate(line):
        if quote:
            if ch == quote:
                quote = None
        elif ch in '"\'':
            if ch == "'" and line[i + 2:i + 3] != "'":
                continue                # a lone ' is not a quote
            quote = ch
        elif ch == ';':
            return line[:i], line[i:]
    return line, ''


def format_line(line):
    code, comment = split_line(line.rstrip())
    if not comment or not code.strip():
        return line.rstrip()            # comment-only, code-only or blank
    code = code.rstrip()
    return code.ljust(COMMENT_COLUMN - 1) + ' ' + comment


def main(args):
    check = args[:1] == ['--check']
    paths = args[1:] if check else args
    untidy = []
    for path in paths:
        text = open(path, encoding='latin-1').read()
        lines = text.split('\n')
        tidy = '\n'.join(format_line(l) for l in lines)
        if tidy != text:
            untidy.append(path)
            if not check:
                open(path, 'w', encoding='latin-1').write(tidy)
    for path in untidy:
        print(('needs formatting: ' if check else 'formatted: ') + path)
    return 1 if (check and untidy) else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
