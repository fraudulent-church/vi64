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

"""Free disk blocks in the header: read at open, after :w and every
5 minutes of the jiffy clock (at a pause)."""
import sys, os, time
sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'tools'))
sys.path.insert(0, os.path.dirname(__file__))
from test_vi64 import P, NAME, check, eq, FAILS
from harness import Ed, settle, wait, key_now
from c64sim import Drive

K = 1024
FIVE_MIN = 5 * 60 * 60

def mk(text='one\rtwo\rthree\r', name='t', reu=None, drive=None):
    d = drive or Drive()
    d.put_seq(NAME(name), P(text))
    e = Ed(d, reu=reu)
    e.open(name)
    return e, d

def ti(e):
    m = e.m.mem
    return m[0xa0] << 16 | m[0xa1] << 8 | m[0xa2]

def set_ti(e, v):
    v %= 5184000
    e.m.mem[0xa0] = v >> 16; e.m.mem[0xa1] = (v >> 8) & 0xff; e.m.mem[0xa2] = v & 0xff

def pause(e, keys=''):
    """keys, then a pause long enough for background work (2.5 s)"""
    e.keys(keys)
    wait(e, 2.5)

def shown(e):
    """the number left in the header, None if there is none"""
    h = e.m.screen_plain(0)
    w = h[1:].split(' ')
    if len(w) > 1 and w[1] == 'free':
        return w[0]
    return None

def t_shown_at_open():
    e, d = mk()
    eq(d.stats['dir_reads'], 1, 'one directory read when the file opens')
    eq(shown(e), str(d.last_free), 'count shown')
    h = e.m.screen_plain(0)
    check(h.startswith(' %d free  t ' % d.last_free), 'layout: %r' % h)
    check(h.rstrip().endswith('ram 1%'), 'gauge still top right: %r' % h)
    opens = [l for l in d.log if l[0] == 'open' and l[1] == 0]
    eq(opens[-1][2], b'$:\x01', 'directory of the current partition, a name no file has')
    eq(e.m.lfs.get(4), None, 'directory channel closed')
    eq(d.ch.get(0), None, 'drive channel 0 closed')

def t_prefix():
    d = Drive()
    d.put_seq(NAME('t'), P('a\r'))
    e = Ed(d)
    e.open('0:t')
    opens = [l for l in d.log if l[0] == 'open' and l[1] == 0]
    eq(opens[-1][2], b'$0:\x01', 'same drive/partition prefix as the file')
    eq(shown(e), str(d.last_free), 'count shown with a prefix')

def t_every_5_minutes():
    e, d = mk()
    first = d.last_free
    d.put_seq(b'BIG', b'x' * 254 * 100)       # someone else uses 100 blocks
    pause(e)
    eq(d.stats['dir_reads'], 1, 'no read before 5 minutes')
    eq(shown(e), str(first), 'old count kept')
    set_ti(e, ti(e) + FIVE_MIN - 600)          # about 4:53 after the read
    pause(e)
    eq(d.stats['dir_reads'], 1, 'no read before 5:00')
    set_ti(e, ti(e) + 600)                     # past 5:00
    pause(e)
    eq(d.stats['dir_reads'], 2, 'read again after 5 minutes')
    eq(shown(e), str(first - 100), 'new count shown')
    pause(e)
    pause(e, 'j')
    eq(d.stats['dir_reads'], 2, 'timer restarts after a read')
    set_ti(e, ti(e) + FIVE_MIN)
    pause(e)
    eq(d.stats['dir_reads'], 3, 'and again 5 minutes later')

def t_waits_for_pause():
    e, d = mk('\r'.join('line %d' % i for i in range(50)) + '\r')
    set_ti(e, ti(e) + FIVE_MIN + 10)           # due
    for _ in range(5):
        key_now(e, 'j')                        # a key every 1.5 s: no pause
        wait(e, 1.5)
    eq(d.stats['dir_reads'], 1, 'not while keys keep coming')
    pause(e)
    eq(d.stats['dir_reads'], 2, 'at the next pause')

def t_midnight():
    d = Drive()
    d.put_seq(NAME('t'), P('a\r'))
    e = Ed(d)
    set_ti(e, 5184000 - 600)                   # 23:59:50
    e.open('t')
    eq(d.stats['dir_reads'], 1, 'read at open')
    set_ti(e, 120)                             # 00:00:02, the KERNAL reset TI
    pause(e)
    eq(d.stats['dir_reads'], 2, 'clock past midnight: read again')

def t_after_w():
    e, d = mk()
    n = d.stats['dir_reads']
    e.keys('o' + 'x' * 200 + '{esc}')
    for _ in range(10):
        e.keys('yy20p')
    e.keys(':w{ret}')
    eq(d.stats['dir_reads'], n + 1, ':w reads the count')
    eq(shown(e), str(d.last_free), 'count after :w')
    check('written' in e.status(), ':w message kept: ' + e.status())
    e.keys(':w other{ret}')
    eq(d.stats['dir_reads'], n + 2, ':w name reads the count')
    eq(shown(e), str(d.free_blocks()), 'count after :w name')
    check('written' in e.status(), ':w name message kept: ' + e.status())
    e.keys(':w a*b{ret}')
    eq(d.stats['dir_reads'], n + 2, 'no read when :w fails')

def t_failure():
    d = Drive()
    d.dir_fail = True
    e, d = mk(drive=d)
    h = e.m.screen_plain(0)
    check(h.startswith(' ? free  t '), 'failed read shows ?: %r' % h)
    eq(e.peek('have_file'), 1, 'file opened anyway')
    eq(e.m.lfs.get(4), None, 'directory file closed after a failed read')
    set_ti(e, ti(e) + FIVE_MIN)
    pause(e)
    eq(d.stats['dir_reads'], 0, 'still failing')
    check(e.m.screen_plain(0).startswith(' ? free  t '), 'still ?')
    e.keys('x')
    check(e.rows(1)[0] == 'ne', 'editing works: %r' % e.rows(1))
    d.dir_fail = False
    set_ti(e, ti(e) + FIVE_MIN)
    pause(e)
    eq(shown(e), str(d.last_free), 'next read works')

def t_mid_edit():
    """a read during a pause must not disturb what was being typed"""
    e, d = mk()
    e.keys('ihello')
    set_ti(e, ti(e) + FIVE_MIN)
    pause(e)
    eq(d.stats['dir_reads'], 2, 'read in insert mode')
    e.keys(' world{esc}')
    eq(e.rows(1)[0], 'hello worldone', 'insert mode continues')
    e.keys(':s/wor')
    set_ti(e, ti(e) + FIVE_MIN)
    pause(e)
    eq(d.stats['dir_reads'], 3, 'read at the : prompt')
    e.keys('ld/WOR/{ret}')
    eq(e.rows(1)[0], 'hello WORone', 'command line continues')
    e.keys('3dd')
    set_ti(e, ti(e) + FIVE_MIN)
    e.keys('2')                                # count typed, then a pause
    pause(e)
    e.keys('u')
    eq(e.rows(3), ['hello WORone', 'two', 'three'], 'undo after a read')

def t_layout():
    d = Drive()
    d.total_blocks = 60000                     # a big CMD HD partition
    long = 'abcdefghijklmnop'
    e, d = mk(drive=d, name=long)
    h = e.m.screen_plain(0)
    check(h.startswith(' %d free  %s ' % (d.last_free, long)), '5 digits and a 16 character name: %r' % h)
    check(h.rstrip().endswith('ram 1%') and len(h.rstrip()) == 39, 'gauge ends in column 38: %r' % h)
    # with an REU and a long queue the name is cut, the right side stays
    d2 = Drive()
    d2.total_blocks = 60000
    e, d2 = mk('\r'.join('line %d' % i for i in range(400)) + '\r', reu=512 * K, drive=d2, name=long)
    e.keys(':%s/line/LINE/{ret}')
    h = e.m.screen_plain(0)
    r = h.index('reu ')
    check(h[r - 1] == ' ' and h[r - 2] != ' ', 'name cut one blank before the right side: %r' % h)
    check(h.startswith(' %d free  abcd' % d2.last_free), 'left side kept: %r' % h)
    check(h.rstrip().endswith('ram 4%'), 'right side intact: %r' % h)
    for col, ch in enumerate(e.m.mem[0x400:0x400 + 40]):
        check(ch & 0x80, 'header column %d reversed' % col)

def t_reu_drain_and_read():
    """with an REU: the 5-minute read and the write-behind share the pause"""
    e, d = mk('\r'.join('line %d' % i for i in range(300)) + '\r', reu=512 * K)
    e.keys('dd' * 20)
    set_ti(e, ti(e) + FIVE_MIN)
    settle(e)
    eq(d.stats['dir_reads'], 2, 'read during the pause')
    eq(e.peek('queue_count', 2), 0, 'write-behind finished')
    e.keys(':q!{ret}')
    check(e.exited, 'quits')
    e2 = Ed(d, reu=None)
    e2.open('t')
    eq(e2.rows(1)[0], 'line 20', 'the REL file holds the edits')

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
        print('%-22s %s  (%.0fs)' % (t.__name__, 'ok' if len(FAILS) == n else 'FAILED', time.time() - t0))
    print('\n%d failures' % len(FAILS))
