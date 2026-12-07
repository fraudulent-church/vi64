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

"""The cache format of vi64: lines, the line index and the free record
stack as chains of 45-byte records.

check_cache_file() reads the cache file the simulated drive holds and
checks every chain (the index's and the free stack's, from the header,
and each line's): the links both ways, the flags, the lengths, that no
record is used twice or is both used and free, and that the text the
chains spell out is the text of the SEQ file :w wrote.
"""
import sys, os, random
sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'tools'))
sys.path.insert(0, os.path.dirname(__file__))
from test_vi64 import P, NAME, mk, saved, write, check, eq, FAILS
from test_more import invariants, snapshot_reopen
from harness import Ed, settle, reu_active, pending
from c64sim import Drive, DFile

PIECE_CONTINUED = 0x40
PIECE_NO_RETURN = 0x80
PIECE_LEN = 0x3f


def check_cache_file(e, d, name, tag, expect=None):
    """Check the chains of the cache of file name; returns the text they
    hold (as the SEQ file would have it)."""
    s = e.sym
    f = d.files[NAME(name + '.vr')]
    eq(f.reclen, s['RECORD_LEN'], tag + ': record length')
    rec = lambda n: f.records[n - 1] if n - 1 < len(f.records) else bytearray([0xff] + [0] * (f.reclen - 1))
    hdr = rec(1)
    h = lambda k, n=2: int.from_bytes(hdr[s[k]:s[k] + n], 'little')
    eq(bytes(hdr[0:4]), P('vi64'), tag + ': the header starts with vi64')
    eq(hdr[s['HEADER_VERSION']], s['CACHE_VERSION'], tag + ': cache version')
    nl, hwm, fc = h('HEADER_LINE_COUNT'), h('HEADER_HIGH_WATER'), h('HEADER_FREE_COUNT')
    per = s['RECORD_ENTRIES']
    lo = s['REC_POOL_FIRST']
    chain_recs = {}

    def entries(first, count, what):
        """The entries of a chain of index or free stack records: each
        record's flags are PIECE_TABLE plus how many entries it holds."""
        out, r, prev, k, counts = [], first, 0, 0, []
        while r:
            check(lo <= r < hwm, '%s: %s chain: record %d out of range' % (tag, what, r))
            check(r not in chain_recs, '%s: record %d in two chains' % (tag, r))
            chain_recs[r] = what
            b = rec(r)
            eq(b[0] & 0xc0, s['PIECE_TABLE'], '%s: %s record %d: flags' % (tag, what, r))
            n = b[0] & 0x3f
            check(n <= per, '%s: %s record %d holds %d entries' % (tag, what, r, n))
            counts.append(n)
            eq(b[1] | b[2] << 8, prev, '%s: %s record %d: link back' % (tag, what, r))
            for j in range(n):
                out.append(b[5 + 2 * j] | b[6 + 2 * j] << 8)
            check(not any(b[5 + 2 * n:]), '%s: %s record %d: 0s after its entries' % (tag, what, r))
            prev, r = r, b[3] | b[4] << 8
            k += 1
            if k > 1000:
                check(False, '%s: %s chain loops' % (tag, what))
                break
        eq(len(out), count, '%s: the %s chain holds all its entries' % (tag, what))
        if what == 'free stack':
            # full records but the last; it may keep one record more than it
            # needs (see size_chains)
            check(all(n == per for n in counts[:-2]), '%s: free stack records not full: %r' % (tag, counts))
            check(k <= max(1, -(-(count + 1) // per)), '%s: %s chain has %d records for %d entries'
                  % (tag, what, k, count))
        else:
            # no empty records; no two neighbours that would fit into one
            # (unless they were split from one), at least one record
            check(k >= 1 and all(counts), '%s: index record counts %r' % (tag, counts))
            check(k <= max(1, -(-count // (per // 2)) + 1), '%s: index chain has %d records for %d lines: %r'
                  % (tag, k, count, counts))
        return out
    idx = entries(h('HEADER_INDEX_FIRST'), nl, 'index')
    free = entries(h('HEADER_FREE_FIRST'), fc, 'free stack')
    seen = dict(chain_recs)
    text = bytearray()
    for line, ent in enumerate(idx):
        first, multi = ent & 0x7fff, ent >> 15
        if first == 0:                          # a new, empty line: no record yet
            check(nl == 1, '%s: line %d has no record on disk' % (tag, line))
            text += b'\r'
            continue
        r, prev, pieces, no_ret = first, 0, 0, False
        while r:
            check(lo <= r < hwm, '%s: line %d: record %d out of range' % (tag, line, r))
            check(r not in seen, '%s: record %d in line %d and %r' % (tag, r, line, seen.get(r)))
            seen[r] = line
            b = rec(r)
            flags = b[0]
            check((flags & PIECE_CONTINUED) == (PIECE_CONTINUED if pieces else 0),
                  '%s: line %d record %d: continued flag' % (tag, line, r))
            if pieces == 0:
                no_ret = bool(flags & PIECE_NO_RETURN)
            n = flags & PIECE_LEN
            check(n <= 40, '%s: record %d holds %d bytes' % (tag, r, n))
            eq(b[1] | b[2] << 8, prev, '%s: line %d record %d: link back' % (tag, line, r))
            text += b[5:5 + n]
            prev, r = r, b[3] | b[4] << 8
            pieces += 1
            check(pieces <= 6, '%s: line %d: chain too long' % (tag, line))
            if pieces > 6:
                break
        eq(bool(multi), pieces > 1, '%s: line %d: LINE_MULTI flag' % (tag, line))
        if not no_ret:
            text += b'\r'
    both = set(free) & set(seen)
    check(not both, '%s: records both free and used: %r' % (tag, sorted(both)[:5]))
    check(len(free) == len(set(free)), tag + ': a record twice in the free stack')
    if expect is not None:
        eq(bytes(text), expect, tag + ': the chains hold the text')
    return bytes(text)


def round_trip(text, tag, reu=None):
    d = Drive()
    d.put_seq(NAME('t'), P(text))
    e = Ed(d, reu=reu)
    e.open('t')
    write(e)
    eq(saved(d), P(text), tag + ': :w writes the text back')
    check_cache_file(e, d, 't', tag, P(text))
    e.keys(':q{ret}')
    e2 = Ed(d, reu=reu)
    e2.open('t')
    check('building' not in e2.status() and 'unclean' not in e2.status(), tag + ': cache reused: ' + e2.status())
    e2.keys(':w again{ret}')
    eq(d.files[NAME('again')].data, P(text), tag + ': the reloaded cache holds the text')
    return e2, d


def t_line_lengths():
    lens = [0, 1, 39, 40, 41, 79, 80, 81, 119, 120, 121, 200, 239, 240]
    text = ''.join(''.join(chr(97 + (i + j) % 26) for j in range(n)) + '\r' for i, n in enumerate(lens))
    round_trip(text, 'lengths')
    round_trip(text[:-1], 'lengths, no last RETURN')
    round_trip(text, 'lengths with REU', reu=512 * 1024)


def t_lines_over_240():
    long = ''.join(chr(97 + j % 26) for j in range(600))
    text = 'before\r' + long + '\rafter\r'
    e, d = mk(text)
    eq(e.peek('total_lines', 2), 5, '600 characters become 3 lines (240, 240, 120)')
    write(e)
    eq(saved(d), P(text), 'split lines are joined again by :w')
    check_cache_file(e, d, 't', 'over 240', P(text))


def t_grow_and_shrink():
    e, d = mk('a' * 30 + '\rnext\r')
    e.keys('A' + 'b' * 60 + '{esc}')            # 90 characters: 3 records
    write(e)
    eq(saved(d), P('a' * 30 + 'b' * 60 + '\rnext\r'), 'grown to 3 records')
    check_cache_file(e, d, 't', 'grown', saved(d))
    e.keys('0d50l')                             # 40 left: 1 record
    write(e)
    eq(saved(d), P('a' * 0 + 'b' * 40 + '\rnext\r'), 'shrunk to 1 record')
    check_cache_file(e, d, 't', 'shrunk', saved(d))
    e.keys('u')
    write(e)
    eq(saved(d), P('a' * 30 + 'b' * 60 + '\rnext\r'), 'undo brings the 3 records back')
    check_cache_file(e, d, 't', 'undone', saved(d))
    e.keys('{ctl-r}')
    write(e)
    eq(saved(d), P('b' * 40 + '\rnext\r'), 'redo')
    check_cache_file(e, d, 't', 'redone', saved(d))
    invariants(e, 'grow and shrink')


def t_typing_in_a_long_line():
    e, d = mk('x' * 100 + '\r')
    e.keys('049liINS{esc}')
    write(e)
    eq(saved(d), P('x' * 49 + 'INS' + 'x' * 51 + '\r'), 'insert in the middle of 3 records')
    check_cache_file(e, d, 't', 'typing', saved(d))
    e.keys('A' + 'y' * 200 + '{esc}')           # past LINE_MAX: stops at 240
    check('too long' in e.status(), 'line too long at 240: ' + e.status())
    write(e)
    eq(len(saved(d)), 241, 'the line stops at 240 characters')
    check_cache_file(e, d, 't', 'full line', saved(d))


def t_delete_many_long_lines():
    # lines that are not in the cache: their chains are followed on disk
    text = ''.join(('%04d ' % i) + 'z' * 95 + '\r' for i in range(300))
    e, d = mk(text)
    fc0 = e.peek('free_count', 2)
    e.keys('G')                                 # the start of the file leaves the cache
    e.keys('gg200dd')
    e.keys('x')                                 # a new change: the deleted lines' records go
    write(e)
    eq(saved(d), P(text.split('\r', 200)[200][1:]), '200dd then x')
    freed = e.peek('free_count', 2) - fc0
    # 200 lines of 100 characters: 600 records given back; the x took 3
    # of them for its new copy of the line it changed, the free stack's
    # chain took some to hold the rest, and the index (15 records for 300
    # lines, 5 for 100) gave 10 back
    eq(freed + e.peek('free_chain_len', 2) - 10, 597, 'the records of the 200 deleted lines are given back')
    check_cache_file(e, d, 't', 'deleted', saved(d))
    invariants(e, 'deleted long lines')
    # their records are used again: the file does not grow
    hw = e.peek('high_water', 2)
    e.keys('gg30yyP')
    check('too big' not in e.status(), 'the yank fits: ' + e.status())
    write(e)
    eq(e.peek('total_lines', 2), 130, '30 lines put')
    eq(e.peek('high_water', 2), hw, 'records given back are used again for P')
    check_cache_file(e, d, 't', 'reused', saved(d))


def t_put_long_lines():
    e, d = mk('a' * 70 + '\r' + 'b' * 130 + '\rend\r')
    e.keys('2yyG4p')
    write(e)
    eq(saved(d), P('a' * 70 + '\r' + 'b' * 130 + '\rend\r' + ('a' * 70 + '\r' + 'b' * 130 + '\r') * 4), '4p of long lines')
    check_cache_file(e, d, 't', 'put', saved(d))


def t_join_split_long():
    e, d = mk('a' * 35 + '\r' + 'b' * 35 + '\r')
    e.keys('J')                                 # 71 characters: 2 records
    write(e)
    eq(saved(d), P('a' * 35 + ' ' + 'b' * 35 + '\r'), 'J makes a 2-record line')
    check_cache_file(e, d, 't', 'joined', saved(d))
    e.keys('0' + '35li{ret}{esc}')              # split it again
    write(e)
    eq(saved(d), P('a' * 35 + '\r' + ' ' + 'b' * 35 + '\r'), 'RETURN splits it')
    check_cache_file(e, d, 't', 'split', saved(d))


def cache_of(d, name='t'):
    return d.files[NAME(name + '.vr')]


def t_small_new_cache():
    # nothing is set aside: the header, the lines and as many index records as they need
    d = Drive()
    e = Ed(d)
    e.open('new')
    f = cache_of(d, 'new')
    eq(e.peek('high_water', 2), 3, 'a new file: the header and one index record')
    eq(d.blocks(f), 2, 'a new file: 2 blocks (a data block and a side sector)')
    check_cache_file(e, d, 'new', 'new file', P('\r'))
    e, d = mk('hello\r')
    eq(e.peek('high_water', 2), 4, 'one line: the header, its record and one index record')
    eq(d.blocks(cache_of(d)), 2, 'one line: 2 blocks')
    text = ''.join(('%03d ' % i) + 'x' * 36 + '\r' for i in range(100))
    e, d = mk(text)
    f = cache_of(d)
    eq(e.peek('high_water', 2), 1 + 1 + 100 + 5, '100 lines: 100 line records and 5 index records')
    eq(d.blocks(f), 20, '100 lines of 40 characters take 20 blocks')
    check_cache_file(e, d, 't', '100 lines', P(text))


def t_index_grows_and_shrinks():
    text = ''.join('line %d\r' % i for i in range(5))
    e, d = mk(text)
    eq(e.peek('index_chain_len', 2), 1, '5 lines: one index record')
    e.keys('yGG12p')                            # 5 + 60 lines
    eq(e.peek('total_lines', 2), 65, '65 lines')
    eq(e.peek('index_chain_len', 2), 4, '65 lines: four index records')
    write(e)
    check_cache_file(e, d, 't', 'grown', saved(d))
    invariants(e, 'grown')
    e.keys(':q{ret}')
    e2 = Ed(d)
    e2.open('t')
    check('building' not in e2.status() and 'unclean' not in e2.status(), 'grown cache reused: ' + e2.status())
    eq(e2.peek('index_chain_len', 2), 4, 'all four index records found again')
    eq(e2.rows(3), ['line 0', 'line 1', 'line 2'], 'the grown cache reads back')
    e2.keys('gg50ddx')                          # 15 lines; the x commits the delete
    eq(e2.peek('index_chain_len', 2), 1, '15 lines: the index gives back three records')
    write(e2)
    check_cache_file(e2, d, 't', 'shrunk', saved(d))
    invariants(e2, 'shrunk')
    hw = e2.peek('high_water', 2)
    e2.keys('yGP')                              # 30 lines: the index takes a record back
    write(e2)
    eq(e2.peek('high_water', 2), hw, 'the records given back are used again')
    check_cache_file(e2, d, 't', 'grown again', saved(d))


def t_free_stack_chain():
    text = ''.join(('%04d ' % i) + 'z' * 95 + '\r' for i in range(300))
    e, d = mk(text)
    e.keys('gg200ddx')                          # about 600 records given back
    write(e)
    fc = e.peek('free_count', 2)
    check(fc > 500, 'many free records: %d' % fc)
    eq(e.peek('free_chain_len', 2), -(-fc // e.sym['RECORD_ENTRIES']), 'the free stack takes the records it needs')
    check_cache_file(e, d, 't', 'free stack', saved(d))
    invariants(e, 'free stack')
    stack = e.m.under_io(e.sym['FREE_STACK'], 2 * fc)
    e2, d = snapshot_reopen(d, e=e)             # power off, then open it again
    check('building' not in e2.status() and 'unclean' not in e2.status(), 'cache reused: ' + e2.status())
    eq(e2.peek('free_count', 2), fc, 'the free count comes back')
    eq(e2.m.under_io(e2.sym['FREE_STACK'], 2 * fc), stack, 'and so does the free stack')
    e2.keys('gg30yyP')                          # 90 of the records are used again
    check('too big' not in e2.status(), 'the yank fits: ' + e2.status())
    write(e2)
    check(e2.peek('free_chain_len', 2) < e.peek('free_chain_len', 2), 'the free stack gives records back: %d, %d free; %d, %d before'
          % (e2.peek('free_chain_len', 2), e2.peek('free_count', 2), e.peek('free_chain_len', 2), e.peek('free_count', 2)))
    check_cache_file(e2, d, 't', 'free stack used', saved(d))
    invariants(e2, 'free stack used')


def t_broken_chain_rebuilds():
    text = ''.join('line %d\r' % i for i in range(50))
    e, d = mk(text)
    e.keys(':q{ret}')
    f = cache_of(d)
    hdr = f.records[0]
    first = hdr[e.sym['HEADER_INDEX_FIRST']] | hdr[e.sym['HEADER_INDEX_FIRST'] + 1] << 8
    second = f.records[first - 1][3] | f.records[first - 1][4] << 8
    f.records[second - 1][0] = 0                # not an index record any more
    e2 = Ed(d)
    e2.open('t')
    eq(e2.peek('total_lines', 2), 50, 'a broken index chain: the cache is built again')
    eq(e2.rows(2), ['line 0', 'line 1'], 'from the SEQ file')
    check_cache_file(e2, d, 't', 'rebuilt', P(text))


def t_index_disk_full():
    # the index needs a new record just as the disk fills: the sync fails,
    # the header stays unclean, and a later sync makes it good
    # 20 lines in 25 records: with the header and the index record the
    # file fills 27 of the 28 records its 5 blocks hold
    text = ''.join('line %d\r' % i for i in range(15)) + ('q' * 80 + '\r') * 5
    e, d = mk(text)
    eq(e.peek('index_chain_len', 2), 1, '20 lines: one index record')
    hw = e.peek('high_water', 2)
    blocks = lambda n: (n * 45 + 253) // 254
    check(blocks(hw) == blocks(hw - 1) < blocks(hw + 1), 'one record left in the last block')
    d.enforce_space = True                      # no more blocks
    d.total_blocks -= d.free_blocks()
    e.keys('yyp')                               # 21 lines: the new line fits, its index record not
    settle(e)                                   # the records reach the disk in a pause,
    e.keys(':')                                 # and ':' writes the rest and shows the error
    check('disk full' in e.status().lower(), 'the new index record does not fit: ' + e.status())
    e.keys('{esc}')
    eq(cache_of(d).records[0][e.sym['HEADER_CLEAN']], 0, 'the header says unclean')
    d.total_blocks += 10
    e.keys('x')
    settle(e)
    check('full' not in e.status().lower(), 'room again: ' + e.status())
    eq(e.peek('need_sync', 1), 0, 'synced')
    eq(cache_of(d).records[0][e.sym['HEADER_CLEAN']], 1, 'the header is clean again')
    write(e)
    check_cache_file(e, d, 't', 'after disk full', saved(d))
    invariants(e, 'after disk full')


def rel_ops(d):
    return d.stats['rel_writes'], d.stats['rel_reads']


def index_counts(e):
    n = e.peek('index_chain_len', 2)
    return [c & 0x3f for c in e.m.under_io(e.sym['INDEX_COUNTS'], n)]


def t_counted_index():
    # adding or deleting a line rewrites only the index record that holds it
    text = ''.join('line %d\r' % i for i in range(1000))
    e, d = mk(text)
    eq(index_counts(e), [20] * 50, 'built packed: 20 lines a record')
    e.keys('5G')
    settle(e)
    w0, _ = rel_ops(d)
    e.keys('dd')
    settle(e)
    w, _ = rel_ops(d)
    check(w - w0 <= 4, 'dd near the top writes %d records' % (w - w0))
    eq(index_counts(e)[:2], [19, 20], 'only the first record holds fewer')
    e.keys('o new{esc}o new{esc}')                 # 21 lines in the first record: split
    settle(e)
    c = index_counts(e)
    eq(c[:3], [10, 11, 20], 'a full record splits in two')
    e.keys('gg12dd')                               # 10 + 11 - 12 = 9 left: they join
    settle(e)
    eq(index_counts(e)[:2], [9, 20], 'neighbours that fit join (or stay apart): %r' % index_counts(e)[:3])
    e.keys('gg')
    e.keys('yy60p')                                # a big paste: records of 20 and two halves
    settle(e)
    check(all(10 <= n <= 20 for n in index_counts(e)), 'records 10 to 20 full: %r' % index_counts(e)[:8])
    write(e)
    check_cache_file(e, d, 't', 'counted index', saved(d))
    invariants(e, 'counted index')
    e2, d2 = snapshot_reopen(d, e=e)
    eq(index_counts(e2), index_counts(e), 'the counts come back from the disk')
    eq(e2.rows(3), e.rows(3), 'and the text')


def t_index_packs_when_full():
    # when the list of index records in memory has no room for a split, the
    # index is packed into full records again
    n = 6000
    text = ''.join('l%d\r' % i for i in range(n))
    e, d = mk(text)
    eq(e.peek('index_chain_len', 2), n // 20, 'built packed')
    e.keys('yy' + '20jp' * 290)                   # a line into each record: each splits
    settle(e)                                      # (300 records + 290 > INDEX_LIST_MAX)
    k = e.peek('index_chain_len', 2)
    check(k <= e.sym['INDEX_LIST_MAX'], 'the list stays within its room: %d' % k)
    c = index_counts(e)
    # without packing the first records would hold 10 and 11 after their
    # split; packed on the way, they hold 20 each again
    check(c[:4] == [20, 20, 20, 20], 'it was packed on the way: %d records, %r' % (k, c[:6]))
    eq(e.peek('total_lines', 2), n + 290, 'every line put')
    write(e)
    check_cache_file(e, d, 't', 'packed', saved(d))
    invariants(e, 'packed')


def t_repack_on_quit():
    # quitting packs an index that editing loosened by more than 1/8
    text = ''.join('line %d\r' % i for i in range(200))
    e, d = mk(text)
    e.keys('yy' + '20jp' * 9)                     # 9 records split: 19 for 209 lines
    settle(e)
    eq(e.peek('index_chain_len', 2), 19, 'loose after the splits')
    write(e)
    text = saved(d)
    e.keys(':q{ret}')
    check_cache_file(e, d, 't', 'repacked', text)
    e2 = Ed(d)
    e2.open('t')
    eq(index_counts(e2), [20] * 10 + [9], 'packed on quitting')
    e2.keys('gg')
    eq(e2.rows(2), ['line 0', 'line 1'], 'the text is unchanged')
    # a little slack is left alone: packing would rewrite the records after it
    text = ''.join('line %d\r' % i for i in range(1000))
    e, d = mk(text)
    e.keys('100Gyyp')                              # one split: 51 records for 1001 lines
    e.keys(':q!{ret}')
    e2 = Ed(d)
    e2.open('t')
    eq(e2.peek('index_chain_len', 2), 51, 'one record more is not packed away')
    eq(index_counts(e2)[4:7], [20, 10, 11], 'the split records are as they were')
    check_cache_file(e2, d, 't', 'not repacked', None)


def t_write_behind():
    text = ''.join('line %d\r' % i for i in range(200))
    e, d = mk(text)
    if reu_active(e):
        return                                     # (the REU's write cache: test_reu)
    settle(e)
    w0, _ = rel_ops(d)
    e.m.idle_limit = 20                            # no pause
    e.keys('xjxjxddp')
    eq(rel_ops(d)[0], w0, 'commands write nothing while you work')
    check(e.peek('need_sync') == 1, 'it waits')
    # a key during the pause stops the writing at once
    orig = d.write_record
    cnt = [0]
    def wr(c, data):
        orig(c, data)
        cnt[0] += 1
        if cnt[0] == 2:
            e.m.keys.append(0x4a)                  # 'j' arrives
            e.m.mem[0xc6] = 1
    d.write_record = wr
    e.m.idle_limit = 12000
    for _ in range(40):                            # the user pauses
        e.keys('')
        if cnt[0] >= 2:
            break
    del d.write_record
    check(2 <= cnt[0] <= 3, 'a key stops the writing: %d records written' % cnt[0])
    check(pending(e) > 0, 'the rest still waits')
    settle(e)
    eq(pending(e), 0, 'the next pause writes the rest')
    eq(d.files[NAME('t.vr')].records[0][e.sym['HEADER_CLEAN']], 1, 'clean after it')
    # a waiting line whose slot is needed goes to the disk at once
    e.m.idle_limit = 20
    w0, _ = rel_ops(d)
    e.keys('gg' + 'Achanged{esc}j' * 23)           # every line in the cache waits,
    e.keys('G')                                    # then other lines need slots
    check(rel_ops(d)[0] > w0, 'waiting lines were written when their slots were needed')
    e.m.idle_limit = 3000
    settle(e)
    e2, d2 = snapshot_reopen(d, e=e)
    e2.keys('gg')
    check(all(r.endswith('changed') for r in e2.rows(23)), 'and they are on the disk: %r' % e2.rows(3))
    write(e)
    check_cache_file(e, d, 't', 'write-behind', saved(d))
    invariants(e, 'write-behind')


def t_1541_capacity():
    # an empty 1541 disk: 1000 lines of 40 characters fit, :w included
    text = ''.join(('%04d ' % i) + 'w' * 35 + '\r' for i in range(1000))
    d = Drive()
    d.enforce_space = True
    d.put_seq(NAME('t'), P(text))
    e = Ed(d)
    e.open('t')
    eq(e.peek('total_lines', 2), 1000, '1000 lines load on a 1541')
    e.keys('ggdd')
    write(e)
    check('written' in e.status(), ':w on a 1541 with 1000 lines: ' + e.status())
    eq(saved(d), P(text.split('\r', 1)[1]), 'the text after dd')
    print('    1541: %d blocks free after :w' % d.free_blocks())


def t_record_limit():
    e, d = mk('short\r')
    m, s = e.m, e.sym
    hw = 0x7ffe                                 # two record numbers left
    m.mem[s['high_water']] = hw & 255
    m.mem[s['high_water'] + 1] = hw >> 8
    e.keys('o' + 'q' * 100 + '{esc}')           # a 3-record line: does not fit
    check('rel file full' in e.status(), 'REL file full at record 32767: ' + e.status())
    invariants(e, 'record limit')
    e.keys('ddu')


TESTS = [t_line_lengths, t_lines_over_240, t_grow_and_shrink, t_typing_in_a_long_line,
         t_delete_many_long_lines, t_put_long_lines, t_join_split_long, t_small_new_cache,
         t_index_grows_and_shrinks, t_free_stack_chain, t_broken_chain_rebuilds, t_index_disk_full,
         t_counted_index, t_index_packs_when_full, t_repack_on_quit, t_write_behind, t_1541_capacity, t_record_limit]

if __name__ == '__main__':
    import time
    sel = sys.argv[1:]
    for t in TESTS:
        if sel and t.__name__ not in sel:
            continue
        n, t0 = len(FAILS), time.time()
        t()
        print('%-28s %s  (%ds)' % (t.__name__, 'ok' if len(FAILS) == n else 'FAILED', time.time() - t0), flush=True)
    print()
    print(len(FAILS), 'failures')
