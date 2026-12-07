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

"""doc/manual_src.txt -> out/vi64-manual.txt: plain text, no line longer
than 39 characters (a 40th would make vi64 scroll sideways while typing),
only characters that paste safely into VICE (no _ which is back-arrow)."""
import sys, textwrap
W = 39
BAD = set('_{}|~`\\^\t')
src = open(sys.argv[1]).read().split('\n\n')
out = []
for block in src:
    block = block.strip('\n')
    if not block:
        continue
    lines = block.split('\n')
    if block.startswith('@ '):                      # title
        t = block[2:]
        out += [t, '=' * len(t), '']
    elif block.startswith('# '):                    # chapter
        t = block[2:].upper()
        if out and out[-1] != '':
            out.append('')
        out += [t, '-' * len(t), '']
    elif all(l.startswith('>') for l in lines):     # preformatted
        out += [l[2:] if l.startswith('> ') else l[1:] for l in lines] + ['']
    elif lines[0].startswith('- '):                 # list
        for l in lines:
            out += textwrap.wrap(l[2:], W, initial_indent='- ',
                                 subsequent_indent='  ',
                                 break_on_hyphens=False)
        out.append('')
    else:                                           # paragraph
        out += textwrap.wrap(' '.join(lines), W,
                             break_on_hyphens=False) + ['']
while out and out[-1] == '':
    out.pop()
text = '\n'.join(l.rstrip() for l in out) + '\n'
for n, l in enumerate(text.split('\n'), 1):
    assert len(l) <= W, (n, len(l), l)
    assert not (set(l) & BAD), (n, l)
    assert all(32 <= ord(c) < 127 for c in l), (n, l)
open(sys.argv[2], 'w', newline='\n').write(text)
print(len(text.split('\n')) - 1, 'lines,', len(text), 'bytes')
