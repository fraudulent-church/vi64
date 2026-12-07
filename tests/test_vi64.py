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
from harness import Ed, parse_keys
from c64sim import Drive, A2P


def P(s):
    """ASCII as typed on the C64 (lowercase mode) -> PETSCII bytes."""
    return bytes(A2P(c) for c in s)

def NAME(s):
    return P(s)

def lines_of(data):
    return data.split(b'\r')

def mk(text, name='t', drive=None):
    d = drive or Drive()
    d.put_seq(NAME(name), P(text))
    e = Ed(d)
    e.open(name)
    return e, d

def saved(d, name='t'):
    return d.files[NAME(name)].data

def write(e):
    e.keys(':w{ret}')

FAILS = []
def check(cond, msg):
    if not cond:
        FAILS.append(msg)
        print("FAIL:", msg)

def eq(a, b, msg):
    if a != b:
        FAILS.append(msg)
        print("FAIL:", msg, "\n   got:     ", repr(a), "\n   expected:", repr(b))

# ------------------------------------------------------------------ tests
def t_open_and_roundtrip():
    text = 'hello world\rsecond line\r\rlast'
    e, d = mk(text)
    eq(e.rows(5), ['hello world', 'second line', '', 'last', '-'], 'display after open')
    write(e)
    eq(saved(d), P(text), 'roundtrip w/o trailing CR')
    check(any(x == ('open', 3, NAME('@:t') + b',S,W') for x in d.log), ':w opens "@:t,s,w"')
    check('written' in e.status(), 'written message: ' + e.status())
    e2, d2 = mk('abc\r')
    write(e2)
    eq(saved(d2), P('abc\r'), 'roundtrip with trailing CR')

def t_basic_edits():
    e, d = mk('one two three\rsecond\rthird\r')
    e.keys('x')                    # ne two three
    e.keys('wdw')                  # ne three
    e.keys('A!{esc}')
    e.keys('j0iX{esc}')            # Xsecond  (X is shifted -> uppercase)
    e.keys('jdd')                  # third deleted
    write(e)
    eq(saved(d), P('ne three!\rXsecond\r'), 'basic edits')

def t_open_lines():
    e, d = mk('a\rb\r')
    e.keys('oA1{esc}')
    e.keys('ggOtop{esc}')
    e.keys('Gox{esc}')
    write(e)
    eq(saved(d), P('top\ra\rA1\rb\rx\r'), 'o and O')

def t_split_join():
    e, d = mk('hello world\r')
    e.keys('wi{ret}{esc}')
    write(e)
    eq(saved(d), P('hello \rworld\r'), 'split')
    e.keys('kJ')
    write(e)
    eq(saved(d), P('hello world\r'), 'J join (keeps single space)')
    e.keys('0i  {esc}')
    e.keys('o   indented{esc}')
    e.keys('kJ')
    write(e)
    eq(saved(d), P('  hello world indented\r'), 'J strips leading blanks')

def t_backspace_join():
    e, d = mk('abc\rdef\r')
    e.keys('ji{del}{esc}')
    write(e)
    eq(saved(d), P('abcdef\r'), 'backspace at col 0 joins')
    e.keys('u')
    write(e)
    eq(saved(d), P('abc\rdef\r'), 'undo of backspace join')

def t_undo_redo():
    e, d = mk('l1\rl2\rl3\rl4\r')
    e.keys('2dd')
    write(e)
    eq(saved(d), P('l3\rl4\r'), '2dd')
    e.keys('u')
    write(e)
    eq(saved(d), P('l1\rl2\rl3\rl4\r'), 'undo 2dd')
    e.keys('{ctl-r}')
    write(e)
    eq(saved(d), P('l3\rl4\r'), 'redo 2dd')
    e.keys('u')
    e.keys('Gonew{ret}lines{esc}')
    e.keys('u')
    write(e)
    eq(saved(d), P('l1\rl2\rl3\rl4\r'), 'undo insert of lines')
    e.keys('ggcwchanged{esc}')
    e.keys('u')
    write(e)
    eq(saved(d), P('l1\rl2\rl3\rl4\r'), 'undo cw')
    e.keys('u')
    check('oldest' in e.status(), 'single level undo message: ' + e.status())

def t_yank_put():
    e, d = mk('a\rb\rc\r')
    e.keys('yyjp')
    write(e)
    eq(saved(d), P('a\rb\ra\rc\r'), 'yy p')
    e.keys('gg2yyGP')
    write(e)
    eq(saved(d), P('a\rb\ra\ra\rb\rc\r'), '2yy G P')
    e.keys('ggdd2p')
    write(e)
    eq(saved(d), P('b\ra\ra\ra\ra\rb\rc\r'), 'dd 2p')
    e2, d2 = mk('hello world\r')
    e2.keys('dwP')
    write(e2)
    eq(saved(d2), P('hello world\r'), 'dw P restores')
    e2.keys('0yw$p')
    write(e2)
    eq(saved(d2), P('hello worldhello \r'), 'yw $p')
    e2.keys('0x3p')
    write(e2)
    eq(saved(d2), P('ehhhllo worldhello \r'), 'x 3p')

def t_counts_and_motions():
    e, d = mk('0 1 2 3 4 5 6 7 8 9\r')
    e.keys('3w')
    eq(e.peek('cursor_col'), 6, '3w column')
    e.keys('d2w')
    write(e)
    eq(saved(d), P('0 1 2 5 6 7 8 9\r'), 'd2w')
    e.keys('$')
    eq(e.peek('cursor_col'), 14, '$ column')
    e.keys('0f5')
    eq(e.peek('cursor_col'), 6, 'f5')
    e.keys('dt8')
    write(e)
    eq(saved(d), P('0 1 2 8 9\r'), 'dt8')
    e.keys('0de')                  # '0' is a 1-char word: e goes to '1'
    write(e)
    eq(saved(d), P(' 2 8 9\r'), 'de')
    e.keys('$db')
    write(e)
    eq(saved(d), P(' 2 9\r'), 'db')

def t_change_ops():
    e, d = mk('alpha beta gamma\rsecond line\r')
    e.keys('wcwBETA{esc}')
    e.keys('j0Cnew{esc}')
    e.keys('ggfgDX')
    write(e)
    eq(saved(d), P('alpha BET \rnew\r'), 'cw C D X')
    e.keys('ccreplaced{esc}')
    write(e)
    eq(saved(d), P('replaced\rnew\r'), 'cc')
    e.keys('j0sN{esc}')
    write(e)
    eq(saved(d), P('replaced\rNew\r'), 's')
    e.keys('0rx')
    e.keys('l2rz')
    write(e)
    eq(saved(d), P('replaced\rxzz\r'), 'r and 2r')
    e.keys('0{pound}{pound}')
    write(e)
    eq(saved(d), P('replaced\rXZz\r'), 'toggle case (pound)')

def t_insert_count_and_dot():
    e, d = mk('x\r')
    e.keys('3ia-{esc}')
    write(e)
    eq(saved(d), P('a-a-a-x\r'), '3i')
    e.keys('2ohi{esc}')
    write(e)
    eq(saved(d), P('a-a-a-x\rhi\rhi\r'), '2o')
    e2, d2 = mk('1\r2\r3\r4\r5\r')
    e2.keys('dd..')
    write(e2)
    eq(saved(d2), P('4\r5\r'), 'dd..')
    e3, d3 = mk('a b c d\r')
    e3.keys('cwX{esc}w.w.')
    write(e3)
    eq(saved(d3), P('X X X d\r'), 'cw then .')
    e4, d4 = mk('abcdef\r')
    e4.keys('x3.')
    write(e4)
    eq(saved(d4), P('ef\r'), 'x 3.')

def t_replace_mode():
    e, d = mk('abcdef\r')
    e.keys('lRXYZ{esc}')
    write(e)
    eq(saved(d), P('aXYZef\r'), 'R')
    e.keys('$Rlonger{esc}')
    write(e)
    eq(saved(d), P('aXYZelonger\r'), 'R past end')

def t_search():
    e, d = mk('foo\rbar\rbaz foo\rqux\r')
    e.keys('/foo{ret}')
    eq((e.peek('cursor_line', 2), e.peek('cursor_col')), (2, 4), '/foo')
    e.keys('n')
    eq((e.peek('cursor_line', 2), e.peek('cursor_col')), (0, 0), 'n wraps')
    check('bottom' in e.status(), 'wrap message: ' + e.status())
    e.keys('?ba{ret}')
    eq((e.peek('cursor_line', 2), e.peek('cursor_col')), (2, 0), '?ba wraps backward')
    e.keys('N')
    eq((e.peek('cursor_line', 2), e.peek('cursor_col')), (1, 0), 'N (forward after ?)')
    e.keys('/nothere{ret}')
    check('not found' in e.status(), 'not found msg: ' + e.status())
    e.keys('G*')
    eq(e.peek('cursor_line', 2), 3, '* on unique word stays')

def t_substitute():
    e, d = mk('a cat and a cat\rcat\rdog\r')
    e.keys(':s/cat/dog/{ret}')
    write(e)
    eq(saved(d), P('a dog and a cat\rcat\rdog\r'), ':s')
    e.keys(':%s/cat/cow/g{ret}')
    write(e)
    eq(saved(d), P('a dog and a cow\rcow\rdog\r'), ':%s g')
    e.keys('u')
    write(e)
    eq(saved(d), P('a dog and a cat\rcat\rdog\r'), 'undo :%s')

def t_persistence():
    d = Drive()
    d.put_seq(NAME('notes'), P('line one\rline two\r'))
    e = Ed(d)
    e.open('notes')
    e.keys('jAchanged{esc}')
    e.keys('Goadded{esc}')
    e.keys(':q{ret}')
    check(not e.exited, ':q refuses when modified')
    check('no write' in e.status(), 'E37 message: ' + e.status())
    e.keys(':q!{ret}')
    check(e.exited, ':q! exits')
    eq(d.files[NAME('notes')].data, P('line one\rline two\r'), 'seq untouched without :w')
    check(NAME('notes.vr') in d.files, 'rel cache kept after exit')
    # reopen: the edit state comes back
    e2 = Ed(d)
    e2.open('notes')
    eq(e2.rows(4), ['line one', 'line twochanged', 'added', '-'], 'state restored from rel')
    check('[modified]' in e2.status(), 'modified flag restored: ' + e2.status())
    eq(e2.peek('cursor_line', 2), 2, 'cursor line restored')
    e2.keys('ZZ')
    check(e2.exited, 'ZZ exits')
    eq(d.files[NAME('notes')].data, P('line one\rline twochanged\radded\r'), 'ZZ writes')
    e3 = Ed(d)
    e3.open('notes')
    check('[modified]' not in e3.status(), 'not modified after ZZ: ' + e3.status())

def t_regenerate_missing_rel():
    d = Drive()
    d.put_seq(NAME('doc'), P('x\ry\r'))
    e = Ed(d)
    e.open('doc')
    e.keys('ddZQ')
    del d.files[NAME('doc.vr')]
    e2 = Ed(d)
    e2.open('doc')
    eq(e2.rows(3), ['x', 'y', '-'], 'rel regenerated from seq')
    check(NAME('doc.vr') in d.files, 'rel recreated')

def t_new_file():
    d = Drive()
    e = Ed(d)
    e.open('fresh')
    check('fresh' in e.status() or '1 lines' in e.status(), 'new file msg: ' + e.status())
    e.keys('ihello{ret}world{esc}:wq{ret}')
    check(e.exited, ':wq exits')
    eq(d.files[NAME('fresh')].data, P('hello\rworld\r'), 'new file written')

def t_long_lines():
    long = ''.join(chr(ord('a') + i % 26) for i in range(600))
    text = 'short\r' + long + '\rend'
    e, d = mk(text)
    write(e)
    eq(saved(d), P(text), 'long line round trip (split in 252 byte pieces)')
    e.keys('j$')
    eq(e.peek('left_col') > 0, True, 'horizontal scroll at end of long piece')
    e2, d2 = mk('x' * 252 + '\ry')
    write(e2)
    eq(saved(d2), P('x' * 252 + '\ry'), 'exactly 252 chars then CR')

def t_full_petscii():
    data = bytes(b for b in range(256) if b != 13) + b'\r' + bytes(range(14, 256)) + b'\r'
    d = Drive()
    d.put_seq(NAME('bin'), data)
    e = Ed(d)
    e.open('bin')
    write(e)
    eq(d.files[NAME('bin')].data, data, 'all byte values round trip')
    # control codes typed in insert mode are stored, not executed
    e2, d2 = mk('\r')
    e2.keys('i{$1c}{$12}x{$92}{$93}{$13}{$85}{ctl-v}{ret}{ctl-v}{esc}{ctl-v}{del}{ctl-v}{up}{ctl-v}000{ctl-v}x41{esc}')
    write(e2)
    eq(saved(d2), bytes([0x1c, 0x12, 0x58, 0x92, 0x93, 0x13, 0x85, 0x0d, 0x5f, 0x14, 0x91, 0x00, 0x41]) + b'\r',
       'insert control codes / ctrl-v literals')
    # a reversed char is displayed for control codes
    row = e2.m.mem[0x428:0x428 + 8]          # first text row
    eq(row[0], 0x9c, 'red color code shown as reversed char')

def t_large_file():
    n = 3000
    text = ''.join('line %d\r' % i for i in range(n))
    e, d = mk(text)
    check('3000 lines' in e.status(), 'large file message: ' + e.status())
    e.keys('G')
    eq(e.peek('cursor_line', 2), n - 1, 'G to last line')
    eq(e.rows()[-1], 'line 2999', 'last line shown at bottom')
    e.keys('1500G')
    eq(e.rows()[11], 'line 1499', '1500G centers the line')
    e.keys('dd')
    e.keys('ggOfirst{esc}')
    e.keys('/line 2500{ret}')
    eq(e.peek('cursor_line', 2), 2500, 'search far forward')
    write(e)
    exp = 'first\r' + ''.join('line %d\r' % i for i in range(n) if i != 1499)
    eq(saved(d), P(exp), 'large file edits saved')
    e.keys(':q{ret}')
    check(e.exited, ':q after :w exits')
    e2 = Ed(d)
    e2.open('t')
    eq(e2.peek('cursor_line', 2), 2500, 'cursor restored in large file')
    e2.keys('gg')
    eq(e2.rows(2), ['first', 'line 0'], 'index restored')

def t_unclean():
    import copy
    from harness import settle
    d = Drive()
    d.put_seq(NAME('u'), P('a\rb\r'))
    e = Ed(d)
    e.open('u')
    e.keys('dd')
    settle(e)                   # the user pauses: the dd reaches the disk
    e.keys('ix{esc}')           # a change that waits for the next pause
    # power off before the pause: the cache on disk is the last pause's,
    # and clean
    e2 = Ed(copy.deepcopy(d))
    e2.open('u')
    eq(e2.rows(2), ['b', '-'], 'state of the last pause')
    check('unclean' not in e2.status(), 'clean: ' + e2.status())
    # power off in the middle of the pause's writes: the header was marked
    # unclean before the first record
    snap, orig = [], d.write_record
    def wr(c, data):
        if len(snap) == 0 and c.rec != 1:
            snap.append(copy.deepcopy(d))
        orig(c, data)
    d.write_record = wr
    settle(e)
    del d.write_record
    d3 = snap[0]
    d3.__dict__.pop('write_record', None)
    e3 = Ed(d3)
    e3.open('u')
    check('unclean' in e3.status(), 'unclean cache detected: ' + e3.status())
    e3.keys(':e!{ret}')
    eq(e3.rows(3), ['a', 'b', '-'], ':e! rebuilds from seq')

def t_edit_other():
    d = Drive()
    d.put_seq(NAME('one'), P('first file\r'))
    d.put_seq(NAME('two'), P('second file\r'))
    e = Ed(d)
    e.open('one')
    e.keys('x:e two{ret}')
    check('no write' in e.status(), ':e refuses when modified')
    e.keys(':e! two{ret}')
    eq(e.rows(1), ['second file'], ':e! two switches')
    e.keys(':e one{ret}')
    eq(e.rows(1), ['irst file'], 'back to one keeps its cached edit')
    e.keys(':e nosuch{ret}')
    check(e.rows(1)[0] in ('', 'irst file'), 'opening a new file name works')

def t_w_other_name():
    e, d = mk('abc\r')
    e.keys(':w copy{ret}')
    eq(d.files[NAME('copy')].data, P('abc\r'), ':w name')
    check(any(x == ('open', 3, NAME('@:copy') + b',S,W') for x in d.log), ':w name uses @:')

def t_prefix_names():
    d = Drive()
    d.put_seq(NAME('x'), P('q\r'))
    e = Ed(d)
    e.open('3:x')
    write(e)
    check(any(x == ('open', 3, NAME('@3:x') + b',S,W') for x in d.log), 'prefix kept for @3:x')
    check(any(x[0] == 'open' and x[2].startswith(NAME('3:x.vr')) for x in d.log), 'rel opened with prefix')

def t_long_name():
    d = Drive()
    nm = 'abcdefghijklmnop'
    d.put_seq(NAME(nm), P('z\r'))
    e = Ed(d)
    e.open(nm)
    rels = [k for k in d.files if k.endswith(NAME('.vr'))]
    check(len(rels) == 1 and len(rels[0]) == 16, 'long name cache: %r' % rels)
    eq(e.rows(1), ['z'], 'long name opens')

def t_foreign_rel():
    d = Drive()
    d.put_seq(NAME('f'), P('z\r'))
    from c64sim import DFile
    f = DFile('REL', reclen=254)
    f.records = [bytearray(b'XXXX' + bytes(250))]
    d.files[NAME('f.vr')] = f
    e = Ed(d)
    e.open('f')
    check('not a vi64 cache' in e.status() or 'not a vi64 cache' in '\n'.join(e.screen()), 'foreign rel refused')
    check(d.files[NAME('f.vr')].records[0][:4] == b'XXXX', 'foreign rel untouched')

def t_scrolling():
    text = ''.join('r%d\r' % i for i in range(100))
    e, d = mk(text)
    e.keys('{ctl-f}')
    eq(e.peek('top_line', 2), 21, 'ctrl-f')
    e.keys('{ctl-b}')
    eq(e.peek('top_line', 2), 0, 'ctrl-b')
    e.keys('{ctl-d}')
    eq(e.peek('cursor_line', 2), 33, 'ctrl-d (after ctrl-b put the cursor on the last row)')
    e.keys('50j')
    eq(e.peek('cursor_line', 2), 83, '50j')
    e.keys('L')
    eq(e.peek('cursor_line', 2), e.peek('top_line', 2) + 22, 'L')
    e.keys('H')
    eq(e.peek('cursor_line', 2), e.peek('top_line', 2), 'H')

def t_dG_and_empty():
    e, d = mk('a\rb\rc\r')
    e.keys('dG')
    eq(e.rows(2), ['', '-'], 'dG leaves empty buffer')
    e.keys('u')
    write(e)
    eq(saved(d), P('a\rb\rc\r'), 'undo dG')
    e.keys('jdG')
    write(e)
    eq(saved(d), P('a\r'), 'dG from line 2')

def t_rel_records_reused():
    e, d = mk('a\rb\rc\r')
    before = len(d.files[NAME('t.vr')].records)
    for i in range(30):
        e.keys('x')
        e.keys('u')
        e.keys('{ctl-r}')
        e.keys('ia{esc}')
    write(e)
    after = len(d.files[NAME('t.vr')].records)
    check(after - before < 10, 'records are recycled (grew %d)' % (after - before))

def t_nocr_transfer():
    e, d = mk('abc')
    e.keys('onew{esc}')
    write(e)
    eq(saved(d), P('abc\rnew'), 'o after last line w/o CR keeps no final CR')

def t_regression_status():
    e, d = mk('abc\r')
    e.keys('lll')
    check(e.status().rstrip().endswith('1,3'), 'ruler: ' + e.status())

ALL = [v for k, v in sorted(globals().items()) if k.startswith('t_')]

if __name__ == '__main__':
    sel = sys.argv[1:]
    for t in ALL:
        if sel and not any(s in t.__name__ for s in sel):
            continue
        n = len(FAILS)
        try:
            t()
        except Exception as ex:
            import traceback; traceback.print_exc()
            FAILS.append('%s: exception %s' % (t.__name__, ex))
        print('%-28s %s' % (t.__name__, 'ok' if len(FAILS) == n else 'FAILED'))
    print('\n%d failures' % len(FAILS))
