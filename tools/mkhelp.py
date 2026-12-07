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

import sys
s = open(sys.argv[1]).read()
out = bytearray()
for line in s.split('\n')[:-1]:
    L = line.replace('{ESC}', '\x01').replace('{UP}', '\x02').replace('{POUND}', '\x03')
    assert len(L) <= 40, (len(L), line)
    for ch in L:
        c = ord(ch)
        if ch == '\x01': out.append(0x5f)
        elif ch == '\x02': out.append(0x5e)
        elif ch == '\x03': out.append(0x5c)
        elif 'a' <= ch <= 'z': out.append(c - 0x20)
        elif 'A' <= ch <= 'Z': out.append(c + 0x80)
        else: out.append(c)
    out.append(13)
open(sys.argv[2], 'wb').write(out)
