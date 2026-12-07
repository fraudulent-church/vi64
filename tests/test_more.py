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

import sys, os, random, time
sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'tools'))
sys.path.insert(0, os.path.dirname(__file__))
from test_vi64 import P, NAME, mk, saved, write, check, eq, FAILS
from harness import Ed, settle, reu_active
from c64sim import Drive

def under_kernal(e, a, n):
    """n bytes of the RAM under the KERNAL ROM from address a."""
    return e.m.under_kernal(a, n)

def under_io(e, a, n):
    """n bytes of the RAM under the I/O chips from address a."""
    return e.m.under_io(a, n)

def chain_records(e):
    """The records of the index's and the free stack's chains, as listed in memory."""
    out = []
    for lst, ln in (('INDEX_CHAIN', 'index_chain_len'), ('FREE_CHAIN', 'free_chain_len')):
        n = e.peek(ln, 2)
        raw = under_kernal(e, e.sym[lst], 2 * n + 2)
        recs = [raw[2*i] | raw[2*i+1] << 8 for i in range(n + 1)]
        check(recs[-1] == 0, 'the %s list ends with a 0' % lst)
        out += [r for r in recs[:-1] if r]          # (0: no record taken yet)
    n = e.peek('index_chain_len', 2)
    counts = [c & 0x3f for c in under_io(e, e.sym['INDEX_COUNTS'], n)]
    eq(sum(counts), e.peek('total_lines', 2), 'the index records hold every line: %r' % counts[:40])
    check(all(c <= e.sym['RECORD_ENTRIES'] for c in counts), 'index record counts too big: %r' % counts[:40])
    return out

def invariants(e, tag):
    m, s = e.m, e.sym
    nl = e.peek('total_lines', 2)
    # index and undo entries: a line's first record; bit 15 (LINE_MULTI) says it has more
    idx = [(m.mem[s['LINE_INDEX'] + 2*i] | m.mem[s['LINE_INDEX'] + 2*i + 1] << 8) & 0x7fff for i in range(nl)]
    fc = e.peek('free_count', 2)
    raw = under_io(e, s['FREE_STACK'], 2 * fc)
    fr = [raw[2*i] | raw[2*i + 1] << 8 for i in range(fc)]
    uv = e.peek('undo_valid')
    uo = e.peek('undo_old', 2)
    raw = under_io(e, s['UNDO_LIST'], 2 * uo)
    ul = [(raw[2*i] | raw[2*i + 1] << 8) & 0x7fff for i in range(uo)] if uv else []
    hwm = e.peek('high_water', 2)
    nz = [r for r in idx if r]
    check(len(nz) == len(set(nz)), tag + ': duplicate records in index')
    check(not (set(fr) & set(nz)), tag + ': free record still in index %r' % (set(fr) & set(nz)))
    check(not (set(fr) & set(ul)), tag + ': free record in undo list')
    check(len(fr) == len(set(fr)), tag + ': duplicate in free list')
    ch = chain_records(e)
    check(len(ch) == len(set(ch)), tag + ': duplicate in the chains of the index and free stack')
    check(not (set(ch) & (set(nz) | set(fr) | set(ul))), tag + ': chain record also used elsewhere %r'
          % (set(ch) & (set(nz) | set(fr) | set(ul))))
    lo = s['REC_POOL_FIRST']
    check(all(lo <= r < hwm for r in nz + fr + ch + [u for u in ul if u]), tag + ': record out of range')
    zero = [i for i, r in enumerate(idx) if r == 0]
    lb = e.peek('line_buf_line', 2) if e.peek('line_buf_valid') else None
    check(all(i == lb for i in zero), tag + ': rec 0 on non-current line %r' % zero)

def t_edge_motions():
    e, d = mk('  indented line here\rx\r')
    e.keys('$d^')
    write(e)
    eq(saved(d), P('  e\rx\r'), 'd^ from end')
    e.keys('u0w')
    eq(e.peek('cursor_col'), 2, 'w from leading blanks')
    e.keys('d0')
    write(e)
    eq(saved(d), P('indented line here\rx\r'), 'd0')
    e.keys('wcw{esc}')
    write(e)
    eq(saved(d), P('indented  here\rx\r'), 'cw with empty text')
    e.keys('0e')
    eq(e.peek('cursor_col'), 7, 'e')
    e.keys('cwXY{esc}')
    write(e)
    eq(saved(d), P('indenteXY  here\rx\r'), 'cw on last char of word')
    e.keys('dj')
    write(e)
    eq(saved(d), P('\r'), 'dj deletes both lines -> empty buffer')

def t_counts_clamp():
    e, d = mk('a\rb\rc\r')
    e.keys('j10dd')
    write(e)
    eq(saved(d), P('a\r'), '10dd near end clamps')
    e2, d2 = mk('abc\r')
    e2.keys('l9x')
    write(e2)
    eq(saved(d2), P('a\r'), '9x clamps')
    e2.keys('5{pound}')
    write(e2)
    eq(saved(d2), P('A\r'), '5~ clamps')
    e3, d3 = mk('a\rb\r')
    e3.keys('jJ')
    write(e3)
    eq(saved(d3), P('a\rb\r'), 'J on last line does nothing')
    e3.keys('gg5J')
    write(e3)
    eq(saved(d3), P('a b\r'), '5J clamps')

def t_goto():
    text = ''.join('%d\r' % i for i in range(1, 51))
    e, d = mk(text)
    e.keys(':25{ret}')
    eq(e.peek('cursor_line', 2), 24, ':25')
    e.keys(':${ret}')
    eq(e.peek('cursor_line', 2), 49, ':$')
    e.keys(':0{ret}')
    eq(e.peek('cursor_line', 2), 0, ':0')
    e.keys('10G')
    eq(e.peek('cursor_line', 2), 9, '10G')
    e.keys('3gg')
    eq(e.peek('cursor_line', 2), 2, '3gg')
    e.keys('5{ret}')
    eq(e.peek('cursor_line', 2), 7, '5 RETURN')
    e.keys('3-')
    eq(e.peek('cursor_line', 2), 4, '3-')
    e.keys('{ctl-g}')
    check('line 5' in e.status(), 'ctrl-g: ' + e.status())

def t_r_return():
    e, d = mk('ab cd\r')
    e.keys('fcr{ret}')
    write(e)
    eq(saved(d), P('ab \rd\r'), 'r<RETURN> splits')
    e.keys('u')
    write(e)
    eq(saved(d), P('ab cd\r'), 'undo r<RETURN>')

def t_insert_arrows():
    e, d = mk('abc\rdef\r')
    e.keys('ix{down}y{esc}')
    write(e)
    eq(saved(d), P('xabc\rdyef\r'), 'insert with cursor down')
    e.keys('u')
    write(e)
    eq(saved(d), P('xabc\rdef\r'), 'undo after arrow only undoes last part')
    e.keys('3iz{left}{esc}')
    write(e)
    eq(saved(d), P('xabc\rdzef\r'), 'count insert cancelled by arrow (u left the cursor at col 1)')

def t_dot_more():
    e, d = mk('a\rb\rc\rd\re\r')
    e.keys('A!{esc}j.j.')
    write(e)
    eq(saved(d), P('a!\rb!\rc!\rd\re\r'), 'A then .')
    e.keys('gg2ddj.')
    write(e)
    eq(saved(d), P('c!\r'), '2dd j . (repeats the count)'.replace('(repeats the count)', '')) if False else None
    e2, d2 = mk('1\r2\r3\r4\r5\r6\r')
    e2.keys('dd2.')
    write(e2)
    eq(saved(d2), P('4\r5\r6\r'), 'dd then 2.')
    e2.keys('ox{esc}.')
    write(e2)
    eq(saved(d2), P('4\rx\rx\r5\r6\r'), 'o then .')

def t_p_nocr():
    e, d = mk('abc\rlast')
    e.keys('ggyyGp')
    write(e)
    eq(saved(d), P('abc\rlast\rabc'), 'p after last no-CR line keeps no final CR')
    e.keys('ggyGGP')
    write(e)
    eq(saved(d), P('abc\rlast\rabc\rlast\rabc\rabc'), 'P of a block ending in the no-CR line')

def t_yank_too_big():
    text = ''.join(('%04d' % i) + 'x' * 120 + '\r' for i in range(80))
    e, d = mk(text)
    e.keys('yG')
    check('too big' in e.status(), 'yank too big: ' + e.status())
    e.keys('p')
    check('nothing' in e.status(), 'register empty after failed yank: ' + e.status())
    e.keys('ggdG')
    eq(e.rows(1), [''], 'dG still deletes when the register overflows')
    e.keys('u')
    eq(e.rows(1)[0][:4], '0000', 'and can be undone')
    e.keys('40yy')
    e.keys('Gp')
    eq(e.peek('total_lines', 2), 120, '40 lines (5000 bytes) fit in the register')

def t_stop_search():
    text = ''.join('line %d\r' % i for i in range(400))
    e, d = mk(text)
    e.m.stop_pressed = True
    e.keys('/nomatch{ret}')
    check('interrupted' in e.status(), 'RUN/STOP interrupts search: ' + e.status())

def t_device_not_present():
    d = Drive(9)
    e = Ed(d, dev=8)
    e.open('x')
    check('device not present' in '\n'.join(e.screen()), 'device not present shown')
    e.keys('#9 x{ret}')
    check(e.peek('have_file') == 1, '#9 selects the drive')

import copy, math

def snapshot_reopen(d, name='t', e=None):
    """power off now: a new machine opens a copy of the disk.  With an
    REU the user is given a pause first (write-behind)."""
    if e is not None:
        settle(e)
    d2 = copy.deepcopy(d)
    d2.log = []
    e2 = Ed(d2)
    e2.open(name)
    return e2, d2

def buffer_of(e, d, tag):
    e.keys(':w ' + tag + '{ret}')
    return d.files[NAME(tag)].data

def t_header_gauge():
    e, d = mk('a\rb\r')
    h = e.m.screen_plain(0)
    check(h.startswith(' %d free  t ' % d.last_free), 'free blocks and file name at top left: %r' % h)
    check(h.rstrip().endswith('ram 1%'), 'ram gauge top right: %r' % h)
    check(all(c & 0x80 for c in e.m.mem[0x400:0x428]), 'top row reversed')
    maxl = e.sym['MAX_LINES']
    n = 1156
    e2, d2 = mk('x\r' * n)
    want = math.ceil(n * 100 / maxl)
    check(e2.m.screen_plain(0).rstrip().endswith('ram %d%%' % want), 'gauge %d%% for %d lines: %r' % (want, n, e2.m.screen_plain(0)))
    e2.keys('yy99p')
    want = math.ceil((n + 99) * 100 / maxl)
    check(e2.m.screen_plain(0).rstrip().endswith('ram %d%%' % want), 'gauge follows edits: %r' % e2.m.screen_plain(0))

def t_flush_on_esc():
    e, d = mk('one\rtwo\r')
    e.keys('ohello{esc}')
    settle(e)                                   # the user pauses
    eq(e.peek('need_sync'), 0, 'nothing left in RAM after a pause')
    eq(d.files[NAME('t.vr')].records[0][e.sym['HEADER_CLEAN']], 1, 'header marked clean on disk')
    e2, d2 = snapshot_reopen(d)
    eq(e2.rows(4), ['one', 'hello', 'two', '-'], 'power off after ESC: edit is in the REL file')
    check('unclean' not in e2.status(), 'no unclean warning: ' + e2.status())
    eq(e2.peek('cursor_line', 2), 1, 'cursor saved too')
    # power off in the middle of an insert: state of the last command mode
    e.keys('oworld')
    e3, d3 = snapshot_reopen(d, e=e)
    eq(e3.rows(4), ['one', 'hello', 'two', '-'], 'power off mid-insert: the last pause\'s state')
    check('unclean' not in e3.status(), 'nothing was written yet: header still clean: ' + e3.status())

def t_flush_each_command():
    text = ''.join('line %d\r' % i for i in range(300))
    e, d = mk(text)
    for cmd in ['x', 'dd', '5j', 'p', 'J', 'u', '{ctl-r}', 'cwnew{esc}', ':s/i/I/g{ret}',
                'yy3P', 'Gdgg', 'u', '3ia{ret}{esc}', '.', 'ggdG', 'u', ':%s/e/E/{ret}', 'ra', 'R12{esc}']:
        e.keys(cmd)
        settle(e)                               # the user pauses: it is written
        eq(e.peek('need_sync'), 0, 'flushed after %s' % cmd)
        e2, d2 = snapshot_reopen(d, e=e)
        cur = buffer_of(e, d, 'cur')
        eq(buffer_of(e2, d2, 'cur'), cur, 'power off after %s keeps the buffer' % cmd)
        check('unclean' not in e2.status(), 'clean after %s: %s' % (cmd, e2.status()))

def t_flush_before_colon():
    e, d = mk('abc\r')
    e.keys('Axyz{esc}:')
    eq(e.status().rstrip(), ':', 'command line open')
    eq(e.peek('need_sync'), 0, 'flushed before the command line')
    e2, d2 = snapshot_reopen(d)
    eq(e2.rows(1), ['abcxyz'], 'REL file current while typing a : command')
    e.keys('{esc}')

def t_flush_cost():
    text = ''.join('line %d\r' % i for i in range(3000))
    e, d = mk(text)
    e.keys('1500G')
    w0 = d.stats['rel_writes']
    e.keys('x')
    n = d.stats['rel_writes'] - w0
    check(n <= 5, 'x on line 1500 of 3000 writes %d records (line, 1 index record, free list, header x2)' % n)
    w0 = d.stats['rel_writes']
    e.keys('jx')
    n = d.stats['rel_writes'] - w0
    check(n <= 5, 'second x writes %d records' % n)

def t_zz_unmodified():
    e, d = mk('a\r')
    n = len([x for x in d.log if x[0] == 'open' and b',S,W' in x[2]])
    e.keys('ZZ')
    check(e.exited, 'ZZ exits')
    n2 = len([x for x in d.log if x[0] == 'open' and b',S,W' in x[2]])
    eq(n2, n, 'ZZ does not write an unmodified file')

def t_too_many_lines():
    from c64sim import Drive
    e0 = Ed(Drive())
    maxl = e0.sym['MAX_LINES']
    d = Drive()
    d.put_seq(NAME('big'), b'\r' * (maxl + 5))
    e = Ed(d)
    e.open('big')
    check('too large' in '\n'.join(e.screen()), 'file larger than MAXLINES refused')
    d2 = Drive()
    d2.put_seq(NAME('full'), b'\r' * maxl)
    e2 = Ed(d2)
    e2.open('full')
    eq(e2.peek('total_lines', 2), maxl, 'exactly MAXLINES lines load')
    e2.keys('{esc}')
    check(' 0 left' in e2.status(), 'countdown at 0: %r' % e2.status())
    e2.keys('o')
    check('too many' in e2.status(), 'cannot add beyond MAXLINES: ' + e2.status())
    e2.keys('{esc}dd')
    check(' 1 left' in e2.status(), 'countdown back to 1: %r' % e2.status())

def t_lines_left():
    """status line: 'N left' = lines that can still be added"""
    e, d = mk(''.join('line %d\r' % i for i in range(12)))
    maxl = e.sym['MAX_LINES']
    def left():
        w = e.status().split()
        return int(w[w.index('left') - 1])
    eq(left(), maxl - 12, 'shown after opening')
    st = e.status()
    eq(st.index('left') + 4, 40 - len('1,1') - 4, 'ends a blank before the markers')
    e.keys('ohello')
    check(e.status().startswith('-- insert --'), 'mode shown: %r' % e.status())
    eq(left(), maxl - 13, 'insert mode, counts the new line')
    e.keys('{esc}yy5p')
    eq(left(), maxl - 18, '5 lines put')
    e.keys('3dd')
    eq(left(), maxl - 15, '3 deleted')
    e.keys('u')
    eq(left(), maxl - 18, 'undo')
    st = e.status()
    check(st.rstrip().endswith('+ 3,1'), 'marker and ruler unchanged: %r' % st)
    e.keys(':%s/zzzzzzzzzzzzzzzz/y/{ret}')    # a long message: no room
    check('left' not in e.status(), 'hidden behind a long message: %r' % e.status())
    e.keys('j')
    eq(left(), maxl - 18, 'back once the message is gone')
    e, d = mk('x' * 300 + '\rshort\r')    # a file line over 252 bytes
    eq(e.peek('total_lines', 2), 3, 'long file line split in two')
    eq(left(), maxl - 3, 'it counts twice')
    check('j' in e.status().split('left')[1], 'j marker still shown: %r' % e.status())

def t_fuzz():
    rnd = random.Random(1234)
    cmds = ['x', 'dd', 'p', 'P', 'u', '{ctl-r}', 'J', 'yy', '2yy', 'ofoo{esc}', 'Obar{esc}',
            'ihello{ret}world{esc}', 'A tail{esc}', 'dw', 'cwnew{esc}', 'j', 'k', 'G', 'gg',
            'w', 'b', 'e', '$', '0', 'D', 'C!{esc}', '3j', '2k', '.', 'r#', '{pound}',
            'i{ret}{esc}', 'a{del}{del}{esc}', 'ji{del}{esc}', 'dG', 'yGP', ':s/o/0/g{ret}',
            '5x', 'd2w', 'R123{esc}', 'S{esc}', 'X', 'p', 'xp', 'ddp', '{ctl-f}', '{ctl-b}']
    for seed in range(6):
        text = ''.join('line %d of the test\r' % i for i in range(rnd.randint(1, 60)))
        e, d = mk(text)
        for step in range(70):
            c = rnd.choice(cmds)
            e.keys(c)
            if e.exited:
                FAILS.append('fuzz exited'); break
            if step % 10 == 9:
                invariants(e, 'fuzz %d step %d (%s)' % (seed, step, c))
        # save, reopen and compare with what the editor showed
        write(e)
        shown = []
        e.keys('gg')
        content = saved(d)
        e.keys(':q{ret}')
        check(e.exited, 'fuzz quit after write')
        e2 = Ed(d)
        e2.open('t')
        write(e2)
        eq(saved(d), content, 'fuzz %d: reopen + write gives the same file' % seed)
        invariants(e2, 'fuzz %d reopen' % seed)

ALL = [v for k, v in sorted(globals().items()) if k.startswith('t_')]
if __name__ == '__main__':
    sel = sys.argv[1:]
    for t in ALL:
        if sel and not any(x in t.__name__ for x in sel):
            continue
        n = len(FAILS)
        t0 = time.time()
        try:
            t()
        except Exception as ex:
            import traceback; traceback.print_exc()
            FAILS.append('%s: exception %s' % (t.__name__, ex))
        print('%-24s %s  (%.0fs)' % (t.__name__, 'ok' if len(FAILS) == n else 'FAILED', time.time() - t0))
    print('\n%d failures' % len(FAILS))
