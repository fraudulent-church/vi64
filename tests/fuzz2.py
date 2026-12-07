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

import sys, os, random
sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'tools'))
sys.path.insert(0, os.path.dirname(__file__))
from test_vi64 import P, NAME, saved, check, eq, FAILS
from test_more import invariants
from harness import Ed, settle
from c64sim import Drive

CMDS = ['x', 'dd', 'p', 'P', 'u', '{ctl-r}', 'J', 'yy', '3yy', 'ofoo{esc}', 'Obar{esc}',
        'ihello{ret}world{esc}', 'A tail{esc}', 'dw', 'cwnew{esc}', 'j', 'k', 'G', 'gg', '5G',
        'w', 'b', 'e', 'W', 'B', 'E', '$', '0', 'D', 'C!{esc}', '3j', '2k', '.', 'r#', '{pound}',
        'i{ret}{esc}', 'a{del}{del}{esc}', 'ji{del}{esc}', 'dG', 'yGP', ':s/o/0/g{ret}',
        ':%s/e/E/{ret}', '5x', 'd2w', 'R123{esc}', 'S{esc}', 'X', 'xp', 'ddp', '{ctl-f}', '{ctl-b}',
        'i{$12}{$1c}{$93}{esc}', 'i{ctl-v}{ret}{ctl-v}000{esc}', '3ia{esc}', '2Oz{esc}', 'dj', 'dk',
        'yjp', 'cc{esc}', 'v', 'fe;', 'Fo,', 'dte', '/line{ret}', 'n', 'N', '*', '10l', '20h',
        'I>{esc}', 'A{ret}{ret}{esc}', '{ctl-d}', '{ctl-u}', 'H', 'L', 'M', '200x', 'ylP', '~']

def rnd_text(r):
    out = []
    for i in range(r.randint(1, 80)):
        k = r.random()
        if k < 0.05:
            out.append(''.join(r.choice('abcdefgh ') for _ in range(r.randint(253, 600))))
        elif k < 0.15:
            out.append(''.join(chr(r.choice([0x12, 0x92, 0x05, 0x1c, 0x93, 0x41, 0x20])) for _ in range(r.randint(0, 30))))
        else:
            out.append('line %d of the %s test' % (i, r.choice(['fuzz', 'other', 'odd'])))
    t = '\r'.join(out)
    if r.random() < 0.8:
        t += '\r'
    return t

def run(seed, steps=90):
    r = random.Random(seed)
    d = Drive()
    text = rnd_text(r)
    d.put_seq(NAME('f'), bytes(ord(c) if ord(c) < 128 and not c.isalpha() else (ord(c.upper()) if c.isalpha() else ord(c)) for c in text))
    e = Ed(d)
    e.open('f')
    for step in range(steps):
        c = r.choice(CMDS)
        e.keys(c)
        if r.random() < 0.1:
            settle(e)                  # REU: a pause, the write-behind drains
        if e.exited:
            FAILS.append('seed %d exited on %s' % (seed, c)); return
        if step % 15 == 14:
            invariants(e, 'seed %d step %d (%s)' % (seed, step, c))
    # state before quitting, as written by :w to a scratch name
    e.keys(':w before{ret}')
    before = d.files[NAME('before')].data
    cur = (e.peek('cursor_line', 2), e.peek('cursor_col'))
    e.keys(':q!{ret}')
    check(e.exited, 'seed %d :q!' % seed)
    e2 = Ed(d)
    e2.open('f')
    e2.keys(':w after{ret}')
    eq(d.files[NAME('after')].data, before, 'seed %d: cached state survives quit/reopen' % seed)
    eq((e2.peek('cursor_line', 2), e2.peek('cursor_col')), cur, 'seed %d: cursor restored' % seed)
    invariants(e2, 'seed %d reopen' % seed)
    check('unclean' not in e2.status(), 'seed %d: clean after quit' % seed)

if __name__ == '__main__':
    a, b = int(sys.argv[1]), int(sys.argv[2])
    for s in range(a, b):
        n = len(FAILS)
        try:
            run(s)
        except Exception as ex:
            import traceback; traceback.print_exc()
            FAILS.append('seed %d: %s' % (s, ex))
        print('seed', s, 'ok' if len(FAILS) == n else 'FAILED', flush=True)
    print(len(FAILS), 'failures')
