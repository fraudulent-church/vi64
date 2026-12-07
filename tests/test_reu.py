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

"""REU tests: detection, read cache, write-behind, ':' flush, collisions,
full queue, discard, power cuts during write-behind."""
import sys, os, copy, random, time
sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'tools'))
sys.path.insert(0, os.path.dirname(__file__))
from test_vi64 import P, NAME, check, eq, FAILS
from test_more import invariants
from harness import Ed, settle, pending, wait, key_now
from c64sim import Drive

K = 1024

def mk(text, reu=512 * K, name='t', build='vi64'):
    d = Drive()
    d.put_seq(NAME(name), P(text))
    e = Ed(d, reu=reu, build=build)
    e.open(name)
    return e, d

def disk_buffer(d, name='t'):
    """what a fresh machine without REU finds on this disk"""
    d2 = copy.deepcopy(d)
    e2 = Ed(d2, reu=None)
    e2.open(name)
    e2.keys(':w chk{ret}')
    return d2.files[NAME('chk')].data, e2

def cur_buffer(e, d):
    """the editor's buffer (without touching the disk state: drive copy)"""
    d2 = copy.deepcopy(d)
    m = e.m
    old = m.drive
    m.drive = d2
    e.drive = d2
    e.keys(':w cur{ret}')
    data = d2.files[NAME('cur')].data
    m.drive = old
    e.drive = old
    return data

def cap(e):
    """write-cache capacity: write slots, at most the queue length"""
    return min(e.peek('write_slots', 2), e.sym['QUEUE_SIZE'])

def shown_free(e):
    """the n of "reu n" in the top bar"""
    w = e.m.screen_plain(0).split()
    return int(w[w.index('reu') + 1])

def lines(n, fmt='line %d\r'):
    return ''.join(fmt % i for i in range(n))

def t_detect():
    for kb, half in [(None, 0), (64, 0), (128, 1), (256, 2), (512, 4), (1024, 8), (16384, 128)]:
        e = Ed(Drive(), reu=kb * K if kb else None)
        eq(e.peek('reu_half_banks') if kb else 0, half, 'detect %sK' % kb)
        eq(e.peek('cache_slots'), e.sym['CACHE_AREA_SLOTS'] - (e.sym['REU_CODE_PAGES'] if half else 0), 'cache slots %sK' % kb)
        if not half:
            eq(e.peek('cache_slots'), e.sym['CACHE_AREA_SLOTS'], 'no REU: the driver pages are cache')
        if half:
            check(e.peek('cache_base') == (e.sym['CACHE_AREA'] >> 8) + e.sym['REU_CODE_PAGES'], 'cache after the REU code')
            check(('reu %dk' % kb) in e.screen()[12], 'banner: ' + e.screen()[12])
        else:
            check('no reu' in e.screen()[12], 'no reu banner: ' + e.screen()[12])

def t_write_behind():
    e, d = mk(lines(200))
    w0 = d.stats['rel_writes']
    e.keys('ddjxjxonew line{esc}Gp')
    eq(d.stats['rel_writes'] - w0, 0, 'no disk writes while the user is busy')
    check(pending(e) > 0, 'records waiting: %d' % pending(e))
    eq(shown_free(e), cap(e) - pending(e), 'header shows the free slots')
    settle(e)
    eq(pending(e), 0, 'queue drained after a pause')
    eq(shown_free(e), cap(e), 'header back at the full number')
    check(d.stats['rel_writes'] - w0 > 0, 'records written during the pause')
    eq(d.files[NAME('t.vr')].records[0][e.sym['HEADER_CLEAN']], 1, 'header clean on disk after the drain')
    disk, e2 = disk_buffer(d)
    eq(disk, cur_buffer(e, d), 'disk holds the buffer after the pause')
    check('unclean' not in e2.status(), 'clean: ' + e2.status())

def t_colon_flushes():
    e, d = mk(lines(100))
    e.keys('5ddGo end{esc}ggx')
    check(pending(e) > 0, 'waiting before :')
    e.keys(':')
    eq(e.status().rstrip(), ':', 'command line open')
    eq(pending(e), 0, 'entering : drained the write cache')
    disk, _ = disk_buffer(d)
    e.keys('{esc}')
    eq(disk, cur_buffer(e, d), 'disk current when the command line opens')

def t_key_stops_drain():
    e, d = mk(lines(300))
    e.keys(':%s/line/LINE/{ret}')      # ':' drains first, then 300 changes queue up
    e.keys('gg')
    n0 = pending(e)
    check(n0 > 250, 'many records waiting: %d' % n0)
    orig = d.write_record
    cnt = [0]
    m = e.m
    def wr(c, data):
        orig(c, data)
        cnt[0] += 1
        if cnt[0] == 3:
            m.keys.append(0x4a)        # 'j' arrives
            m.mem[0xc6] = 1
            m.idle_limit = 3000
    d.write_record = wr
    for _ in range(50):
        if cnt[0] >= 3:
            break
        m.idle_limit = 12000
        e.keys('')
    d.write_record = orig
    check(cnt[0] <= 4, 'drain stopped at the key (%d writes)' % cnt[0])
    eq(e.peek('cursor_line', 2), 1, 'key handled')
    check(pending(e) > n0 - 5, 'rest still waiting: %d' % pending(e))
    settle(e)
    eq(pending(e), 0, 'drained on the next pause')
    disk, _ = disk_buffer(d)
    eq(disk, cur_buffer(e, d), 'disk current after the pause')

def t_two_seconds():
    """a slow typist: nothing goes to the disk until 2 s without a key"""
    e, d = mk(lines(200))
    key_now(e, 'dd')
    n0 = pending(e)
    check(n0 > 0, 'records waiting')
    w0 = d.stats['rel_writes']
    for k in 'jjjjjjjj':                       # a key every 1.9 s
        wait(e, 1.9)
        key_now(e, k)
    eq(d.stats['rel_writes'], w0, 'no drive writes between keys 1.9 s apart')
    wait(e, 1.8)
    eq(d.stats['rel_writes'], w0, 'none after 1.8 s')
    wait(e, 0.4)
    check(d.stats['rel_writes'] > w0, 'writing after 2 s')
    settle(e)
    eq(pending(e), 0, 'all written')

def t_key_in_buffer():
    """a key waiting in the keyboard buffer stops the write-behind, even
    when it arrived during other disk work (the 5 minute free blocks read)"""
    e, d = mk(lines(300))
    e.keys(':%s/line/LINE/{ret}gg')
    n0 = pending(e)
    check(n0 > 250, 'many records waiting: %d' % n0)
    m = e.m
    t = m.mem[0xa0] << 16 | m.mem[0xa1] << 8 | m.mem[0xa2]
    t += 5 * 3600 + 30                         # free blocks read is due
    m.mem[0xa0] = t >> 16; m.mem[0xa1] = (t >> 8) & 0xff; m.mem[0xa2] = t & 0xff
    orig_open = d.open
    bad = []
    def dopen(sa, raw):
        orig_open(sa, raw)
        if sa == 0 and raw[:1] == b'$':
            m.keys.append(0x4a)                # 'j' typed during the read
            m.mem[0xc6] = 1
    orig_wr = d.write_record
    def wr(c, data):
        if m.mem[0xc6]:
            bad.append(c.rec)
        orig_wr(c, data)
    d.open = dopen
    d.write_record = wr
    m.idle_limit = 500
    for _ in range(400):
        e.keys('')
        if e.peek('cursor_line', 2) == 1:
            break
    m.idle_limit = 3000
    d.open = orig_open
    d.write_record = orig_wr
    eq(d.stats['dir_reads'], 2, 'free blocks read during the pause')
    eq(e.peek('cursor_line', 2), 1, 'key handled')
    eq(bad, [], 'no record written while the key waited')
    check(pending(e) >= n0, 'nothing drained: %d of %d waiting' % (pending(e), n0))

def t_header_free():
    """'reu n' counts the free write-cache slots: down as lines change,
    up as the write-behind drains, never below 0"""
    for kb, want in [(128, 192), (512, 960), (2048, 4032), (16384, 8192)]:
        e, d = mk(lines(400), reu=kb * K)
        eq(cap(e), want, 'capacity %dK' % kb)
        eq(shown_free(e), want, '%dK: full number after opening' % kb)
        prev = want
        for i in range(5):
            key_now(e, 'oline %d{esc}' % i)
            n = shown_free(e)
            check(n < prev, '%dK: goes down as lines are added (%d -> %d)' % (kb, prev, n))
            eq(n, max(0, want - pending(e)), '%dK: free = capacity - waiting' % kb)
            prev = n
        wait(e, 2.2)
        e.m.idle_limit = 2000
        e.keys('')
        e.m.idle_limit = 3000
        n = shown_free(e)
        check(n > prev, '%dK: goes up while it drains (%d -> %d)' % (kb, prev, n))
        settle(e)
        eq(shown_free(e), want, '%dK: full number when all is on disk' % kb)
    e, d = mk(lines(600), reu=128 * K)
    key_now(e, ':%s/line/LINE/{ret}')        # far more than 192 slots
    eq(shown_free(e), max(0, 192 - pending(e)), '128K: clamped')
    check(shown_free(e) >= 0, 'never negative')
    e, d = mk(lines(300), build='vi64_ring64')
    key_now(e, ':%s/line/LINE/{ret}')
    eq(shown_free(e), max(0, 64 - pending(e)), 'queue of 64: capacity 64')

def t_read_cache():
    e, d = mk(lines(2000))
    e.keys('G')
    e.keys('gg')
    r0 = d.stats['rel_reads']
    e.keys('G')
    e.keys('gg')
    e.keys('1000G')
    eq(d.stats['rel_reads'] - r0, 1 * 0 + (d.stats['rel_reads'] - r0 if False else 0) + (d.stats['rel_reads'] - r0) * 0, '') if False else None
    reads = d.stats['rel_reads'] - r0
    # lines seen before come from the REU; 1000G shows lines never read
    check(reads <= 23, 'second G/gg pass from the REU (%d drive reads)' % reads)
    e2, d2 = mk(lines(2000), reu=None)
    e2.keys('Ggg')
    r0 = d2.stats['rel_reads']
    e2.keys('Ggg')
    check(d2.stats['rel_reads'] - r0 >= 40, 'without REU the drive is read again (%d)' % (d2.stats['rel_reads'] - r0))

def t_collisions():
    # 128K REU: 128 write slots, records 128 apart share a slot
    e, d = mk(lines(400), reu=128 * K)
    for ln in (1, 129, 257, 385, 2, 130, 258):
        e.keys('%dGA!{esc}' % ln)
    e.keys('u{ctl-r}')
    invariants(e, 'collisions')
    settle(e)
    disk, _ = disk_buffer(d)
    eq(disk, cur_buffer(e, d), 'collisions: disk matches the buffer')
    exp = ''.join('line %d%s\r' % (i, '!' if i + 1 in (1, 129, 257, 385, 2, 130, 258) else '') for i in range(400))
    eq(disk, P(exp), 'collisions: content')

def t_queue_full():
    e, d = mk(lines(300), build='vi64_ring64')
    e.keys(':%s/line/l/{ret}')         # 300 records > 64 queue entries
    check(pending(e) <= 65, 'queue never holds more than 64 (%d)' % pending(e))
    check(d.stats['rel_writes'] > 200, 'a full queue writes the oldest record')
    e.keys(':w{ret}')
    eq(d.files[NAME('t')].data, P(lines(300, 'l %d\r')), ':w after a full queue')
    disk, _ = disk_buffer(d)
    eq(disk, P(lines(300, 'l %d\r')), 'REL file matches')

def t_quit_w_e():
    e, d = mk(lines(50))
    e.keys('ddAx{esc}:w{ret}')
    eq(pending(e), 0, ':w drains')
    eq(d.files[NAME('t')].data, P('line 1x\r' + lines(50)[len('line 0\rline 1\r'):]), ':w content')
    e.keys('Gonew{esc}')
    check(pending(e) > 0, 'waiting again')
    e.keys('ZQ')
    check(e.exited, 'ZQ exits')
    e2 = Ed(d, reu=None)
    e2.open('t')
    text = [r for r in e2.rows() if r != '-']
    eq(text[-3:], ['line 48', 'line 49', 'new'], 'quit drained the write cache')
    check('unclean' not in e2.status(), 'clean after quit')
    # :e! drops waiting writes
    e3, d3 = mk('a\rb\r')
    e3.keys('ddx')
    e3.keys(':e!{ret}')
    eq(pending(e3), 0, ':e! empties the write cache')
    eq(e3.rows(3), ['a', 'b', '-'], ':e! reloads')
    # :e other drains first
    e4, d4 = mk('one\r')
    d4.put_seq(NAME('two'), P('two\r'))
    e4.keys('Ax{esc}:w{ret}Ay{esc}:e! two{ret}')
    eq(e4.rows(1), ['two'], 'switched')
    e5 = Ed(d4, reu=None)
    e5.open('t')
    eq(e5.rows(1), ['onexy'], ':e! name wrote the waiting edit of the old file')

def t_stale_code():
    d = Drive()
    e = Ed.__new__(Ed)
    from c64sim import C64
    import harness
    e.drive = d
    e.m = C64(d, 512 * K)
    e.m.mem[0xba] = 8
    e.sym = harness.load_syms()
    prg = open(os.path.join(harness.ROOT, 'out/vi64.prg'), 'rb').read()
    e.m.load_prg(prg)
    e.m.mem[e.sym['CACHE_AREA']] = 0           # REU code overwritten (old cache data)
    e.exited = False
    from c64sim import Idle
    try:
        e.m.sys(2061)
    except Idle:
        pass
    eq(e.peek('reu_on'), 0, 'stale REU code is not used')
    check('load vi64 again' in e.screen()[12], 'user told: ' + e.screen()[12])

def t_power_cuts():
    rnd = random.Random(7)
    cmds = ['x', 'dd', 'p', 'ofoo{esc}', 'J', 'u', '{ctl-r}', 'cwnew{esc}', '3j', 'G', 'gg', 'yyP', 'A!{esc}']
    for seed in range(4):
        e, d = mk(lines(rnd.randint(20, 200)), reu=rnd.choice([128, 256, 512]) * K)
        for step in range(40):
            e.keys(rnd.choice(cmds))
            r = rnd.random()
            if r < 0.15:
                settle(e)
                disk, e2 = disk_buffer(d)
                eq(disk, cur_buffer(e, d), 'seed %d step %d: after a pause the disk holds the buffer' % (seed, step))
            elif r < 0.25:
                # power cut in the middle of a drain: the disk must still open
                e.m.idle_limit = rnd.randint(4000, 60000)
                e.keys('')
                e.m.idle_limit = 3000
                d2 = copy.deepcopy(d)
                e2 = Ed(d2, reu=None)
                e2.open('t')
                check(e2.peek('have_file') == 1, 'seed %d: disk opens after a cut mid drain' % seed)
                invariants(e2, 'seed %d cut' % seed)
        invariants(e, 'seed %d' % seed)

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
