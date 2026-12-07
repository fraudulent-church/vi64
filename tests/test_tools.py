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

"""SLICE and SPLICE, the companion tools: run in the simulator with the
same drive model as vi64, and with vi64 itself for the cache checks."""
import sys, os, time
sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'tools'))
sys.path.insert(0, os.path.dirname(__file__))
from test_vi64 import P, NAME, check, FAILS
from test_vi64 import eq as _eq


def eq(a, b, msg):
    """as test_vi64.eq, but long byte strings are summarised"""
    if a == b or not (isinstance(a, bytes) and isinstance(b, bytes) and max(len(a), len(b)) > 200):
        return _eq(a, b, msg)
    i = next((k for k in range(min(len(a), len(b))) if a[k] != b[k]), min(len(a), len(b)))
    FAILS.append(msg)
    print("FAIL:", msg, "\n   got %d bytes, expected %d; first difference at %d" % (len(a), len(b), i))
from harness import Ed, parse_keys, ROOT
from c64sim import C64, Drive, DFile, Idle, Halt


def asc(bs):
    """PETSCII as printed in lowercase mode -> ASCII text"""
    out = []
    for c in bs:
        if c == 0x0d: out.append('\n')
        elif c == 0x14:
            if out: out.pop()
        elif 0x41 <= c <= 0x5a: out.append(chr(c + 0x20))
        elif 0xc1 <= c <= 0xda: out.append(chr(c - 0x80))
        elif 0x20 <= c <= 0x3f or c in (0x5b, 0x5d, 0x5f, 0x7e): out.append(chr(c))
    return ''.join(out)


class Tool:
    def __init__(self, name, drive, dev=8, stop=False, more=()):
        self.d = drive
        self.more = list(more)
        self.m = C64(drive)
        for d2 in self.more:
            self.m.add_drive(d2)
        self.m.mem[0xba] = dev
        self.out = bytearray()
        orig = self.m.screen_out
        def so(ch):
            self.out.append(ch)
            orig(ch)
        self.m.screen_out = so
        prg = open(os.path.join(ROOT, 'out/%s.prg' % name), 'rb').read()
        # what was in memory before the program: not zeroed
        self.m.mem[0x0801:0xa000] = bytes([0x5a]) * (0xa000 - 0x0801)
        self.m.load_prg(prg)
        self.done = False
        self.stop = stop              # RUN/STOP seen at the n-th check
        self.stops = 0
        k_stop = self.m.k_stop
        def ks():
            self.stops += 1
            if self.stop and self.stops == self.stop:
                self.m.stop_pressed = True
            k_stop()
        self.m.k_stop = ks
        self._run(lambda: self.m.sys(2061))

    def _run(self, f):
        try:
            f()
        except Idle:
            pass
        except Halt:
            self.done = True

    def keys(self, s):
        assert not self.done, "the program has ended"
        self.m.keys.extend(parse_keys(s))
        self._run(lambda: self.m.resume(400_000_000))
        return self

    def text(self):
        t = asc(self.out)
        for l in t.split('\n'):
            check(len(l) < 40, 'a line of 40 characters makes an empty line: %r' % l)
        return t

    def closed(self):
        return not self.m.lfs and not self.d.ch and not any(d2.ch for d2 in self.more)


def seq(d, name, data):
    d.put_seq(NAME(name), data)

def got(d, name):
    return d.get(NAME(name))

def names(d):
    return sorted(k.decode('latin-1') for k in d.files)

def lines(n, fmt='line %d'):
    return P(''.join((fmt % i) + '\r' for i in range(1, n + 1)))

def slice_(d, name, n, extra='', dev=8, stop=False, parts='', more=()):
    t = Tool('slice', d, dev=dev, stop=stop, more=more)
    t.keys(name + '{ret}' + parts + '{ret}' + str(n) + '{ret}' + extra)
    return t

def splice_(d, name, extra='', stop=False, parts='', more=(), dev=8):
    t = Tool('splice', d, dev=dev, stop=stop, more=more)
    t.keys(name + '{ret}' + parts + '{ret}' + extra)
    return t

def parts_of(d, base):
    out = []
    for i in range(1, 100):
        v = got(d, '%s%02d' % (base, i))
        if v is None:
            break
        out.append(v)
    return out

# ------------------------------------------------------------------ slice
def t_slice_basic():
    d = Drive()
    data = lines(25)
    seq(d, 'notes', data)
    t = slice_(d, 'notes', 10)
    check(t.done, 'back to BASIC')
    check(t.closed(), 'all files closed')
    ps = parts_of(d, 'notes')
    eq(len(ps), 3, 'three parts')
    eq(ps[0], lines(10), 'part 1: lines 1-10')
    eq(b''.join(ps), data, 'the parts hold every byte, in order')
    eq([p.count(b'\r') for p in ps], [10, 10, 5], 'lines per part')
    eq(got(d, 'notes'), data, 'the file itself is untouched')
    txt = t.text()
    for l in ('notes01               10 lines', 'notes02               10 lines',
              'notes03                5 lines', '3 parts: 25 lines, %d bytes' % len(data)):
        check(l in txt, 'shown: %r\n%s' % (l, txt))
    check('counting' not in txt, 'a small file is not counted first')
    w = [l for l in d.log if l[0] == 'open' and l[1] == 3]
    eq(w[0][2], b'@:NOTES01,S,W', 'parts written with @: (replace)')

def t_slice_exact_and_no_final_cr():
    d = Drive()
    seq(d, 'a', lines(20))
    slice_(d, 'a', 10)
    eq(len(parts_of(d, 'a')), 2, 'an exact multiple: no empty third part')
    d = Drive()
    seq(d, 'b', P('one\rtwo\rthree'))
    t = slice_(d, 'b', 2)
    eq(parts_of(d, 'b'), [P('one\rtwo\r'), P('three')], 'the last line keeps no RETURN')
    check('b02                    1 lines' in t.text(), 'a last line without RETURN counts')
    check('2 parts: 3 lines, 13 bytes' in t.text(), 'totals: %s' % t.text())

def t_slice_one_line_per_part_and_all_bytes():
    d = Drive()
    data = bytes(range(256)) + b'\r' + bytes(range(255, -1, -1))
    seq(d, 'bin', data)
    slice_(d, 'bin', 1)
    ps = parts_of(d, 'bin')
    eq(b''.join(ps), data, 'every byte value copied')
    eq(len(ps), 4, 'cut after each RETURN (each $0d in the data counts)')

def t_slice_big_file():
    """more than one 32 KB buffer; lines cross the buffer ends"""
    d = Drive()
    d.total_blocks = 3000
    data = P(''.join('%05d ' % i + 'x' * (i % 70) + '\r' for i in range(3000)))
    check(len(data) > 2 * 32768, 'test file is %d bytes' % len(data))
    seq(d, 'big', data)
    t = slice_(d, 'big', 700)
    ps = parts_of(d, 'big')
    eq(len(ps), 5, 'five parts')
    eq(b''.join(ps), data, 'byte for byte')
    eq([p.count(b'\r') for p in ps], [700, 700, 700, 700, 200], 'lines per part')
    check(t.closed(), 'files closed')

def t_slice_old_parts():
    d = Drive()
    seq(d, 'n', lines(5))
    for i in range(1, 6):
        seq(d, 'n%02d' % i, b'old\r')
    seq(d, 'n7', b'not a part\r')
    seq(d, 'nx01', b'not a part\r')
    t = slice_(d, 'n', 2, 'n')
    txt = t.text()
    check('old parts to replace or delete:\nn01 n02 n03 n04 n05\ngo on (y/n)? n' in txt,
          'old parts listed, answer no: %s' % txt)
    eq(got(d, 'n01'), b'old\r', 'no: nothing written')
    check(t.done and t.closed(), 'no: back to BASIC, files closed')
    t = slice_(d, 'n', 2, 'y')
    eq(len(parts_of(d, 'n')), 3, 'yes: three parts')
    for i in (4, 5):
        eq(got(d, 'n%02d' % i), None, 'old n%02d deleted' % i)
    check('deleted n04\ndeleted n05' in t.text(), 'deletions shown')
    eq(got(d, 'n7'), b'not a part\r', 'other names untouched')
    eq(got(d, 'nx01'), b'not a part\r', 'other names untouched (2)')

def t_slice_gap_in_old_parts():
    d = Drive()
    seq(d, 'g', lines(4))
    seq(d, 'g01', b'old\r')
    seq(d, 'g42', b'old\r')
    t = slice_(d, 'g', 2, 'y')
    check('g01 g42' in t.text(), 'a far part is listed')
    eq(got(d, 'g42'), None, 'and deleted')

def t_slice_more_than_99():
    d = Drive()
    seq(d, 'h', lines(1000))
    t = slice_(d, 'h', 5)
    txt = t.text()
    check('counting lines... 1000 lines' in txt, 'counted: %s' % txt)
    check('1000 lines need more than 99 parts.\nuse at least 11 lines per part.' in txt,
          'advice: %s' % txt)
    eq(parts_of(d, 'h'), [], 'nothing written')
    check(not t.done, 'asks again')
    t.keys('11{ret}')
    eq(len(parts_of(d, 'h')), 91, '91 parts of 11 lines')
    eq(b''.join(parts_of(d, 'h')), lines(1000), 'all there')
    eq(t.text().count('counting'), 1, 'counted once')
    # exactly 99 parts
    d = Drive()
    seq(d, 'k', lines(990))
    slice_(d, 'k', 10)
    eq(len(parts_of(d, 'k')), 99, '99 parts are allowed')

def t_slice_bad_input():
    d = Drive()
    seq(d, 'x', lines(3))
    t = Tool('slice', d)
    t.keys('a*b{ret}')
    check('names: 1-16 characters' in t.text(), 'wildcards refused')
    t.keys('seventeen-chars-x{ret}')
    check(t.text().count('names: 1-16') == 2, '17 characters refused')
    t.keys('nothere{ret}')
    check('nothere: no such seq file' in t.text(), 'missing file')
    t.keys('x{ret}{ret}0{ret}')
    check('1 to 65535, please' in t.text(), '0 refused')
    t.keys('65536{ret}')
    check(t.text().count('1 to 65535') == 2, '65536 refused')
    t.keys('{esc}')
    check(t.done and t.closed(), 'back-arrow quits')
    eq(names(d), ['X'], 'nothing written')

def t_slice_drive_and_prefix():
    d = Drive(9)
    seq(d, 'p', lines(4))
    t = Tool('slice', d)                  # loaded from drive 8: no drive 8
    t.keys('p{ret}')
    check('device not present' in t.text(), 'drive 8 absent: %s' % t.text())
    t.keys('#9 0:p{ret}{ret}2{ret}')
    check('drive 9' in t.text(), 'drive shown')
    eq(len(parts_of(d, 'p')), 2, 'sliced on drive 9 with a prefix')
    w = [l for l in d.log if l[0] == 'open' and l[1] == 3]
    eq(w[0][2], b'@0:P01,S,W', 'prefix kept')
    t = Tool('slice', d, dev=9)
    check('drive 9' in t.text(), 'the drive it was loaded from')
    t.keys('{ret}')
    check(t.done and t.closed(), 'return on an empty line quits')

def t_slice_stop():
    d = Drive()
    d.total_blocks = 3000
    data = P('y' * 40 + '\r') * 2000
    seq(d, 's', data)
    seq(d, 's01', b'old\r')
    t = slice_(d, 's', 900, 'y', stop=200)   # while s01 is written
    txt = t.text()
    check('stopped.' in txt and 'the parts are incomplete: slice again.' in txt, txt)
    eq(got(d, 's01'), None, 'the part being written is deleted')
    check(t.done and t.closed(), 'files closed after STOP')
    eq(got(d, 's'), data, 'the file is untouched')
    seq(d, 's01', b'old\r')
    t = slice_(d, 's', 900, 'y', stop=1)     # before the first part
    check('stopped.' in t.text() and 'incomplete' not in t.text(), t.text())
    eq(got(d, 's01'), b'old\r', 'nothing written yet')

# ------------------------------------------------------------------ splice
def t_splice_basic():
    d = Drive()
    seq(d, 'b01', lines(3))
    seq(d, 'b02', P('four\r'))
    seq(d, 'b03', P('five\rsix\r'))
    t = splice_(d, 'b')
    eq(got(d, 'b'), lines(3) + P('four\rfive\rsix\r'), 'joined in order')
    txt = t.text()
    check('joins b01 to b03' in txt, txt)
    check('b03                    2 lines' in txt, txt)
    check('made b\n6 lines, %d bytes' % len(got(d, 'b')) in txt, txt)
    check(t.done and t.closed(), 'files closed')
    eq(got(d, 'splice.tmp'), None, 'no temporary file left')
    for i in (1, 2, 3):
        check(got(d, 'b%02d' % i) is not None, 'parts kept')

def t_splice_roundtrip():
    for data, n in ((lines(2500), 30), (lines(30) + P('no return at the end'), 7),
                    (bytes(range(256)) * 300, 4)):
        d = Drive()
        d.total_blocks = 5000
        seq(d, 'r', data)
        slice_(d, 'r', n)
        d.files.pop(NAME('r'))
        splice_(d, 'r')
        eq(got(d, 'r'), data, 'splice(slice(x)) == x (%d bytes)' % len(data))

def t_splice_middle_without_return():
    d = Drive()
    seq(d, 'm01', P('a\rb'))
    seq(d, 'm02', P('c\rd'))
    t = splice_(d, 'm')
    eq(got(d, 'm'), P('a\rb\rc\rd'), 'a RETURN after a middle part only')
    check('m01                    2 lines' in t.text() and '4 lines' in t.text(), t.text())

def t_splice_gap_and_missing():
    d = Drive()
    seq(d, 'g01', P('1\r'))
    seq(d, 'g02', P('2\r'))
    seq(d, 'g04', P('4\r'))
    t = splice_(d, 'g')
    eq(got(d, 'g'), P('1\r2\r'), 'stops at the first missing part')
    check('missing: g03\nleft out: g04 and on' in t.text(), t.text())
    d = Drive()
    t = splice_(d, 'z')
    check('z01: not found' in t.text(), 'no parts')
    check(not t.done, 'asks again')

def t_splice_replace():
    d = Drive()
    seq(d, 'f', P('old\r'))
    seq(d, 'f01', P('new\r'))
    t = splice_(d, 'f', 'n')
    check('f exists.\nreplace it (y/n)? n' in t.text(), t.text())
    eq(got(d, 'f'), P('old\r'), 'no: unchanged')
    check(t.done and t.closed(), 'closed')
    t = splice_(d, 'f', 'y')
    eq(got(d, 'f'), P('new\r'), 'yes: replaced')
    eq(sorted(names(d)), ['F', 'F01'], 'nothing else on the disk')

def t_splice_stop():
    d = Drive()
    d.total_blocks = 3000
    seq(d, 'q', P('old\r'))
    seq(d, 'q01', P('z' * 39 + '\r') * 1500)
    seq(d, 'q02', P('z\r'))
    t = splice_(d, 'q', 'y', stop=2)
    check('stopped.' in t.text() and 'q is unchanged.' in t.text(), t.text())
    eq(got(d, 'q'), P('old\r'), 'the file is as it was')
    eq(got(d, 'splice.tmp'), None, 'the temporary file is deleted')
    check(t.done and t.closed(), 'closed')
    t = splice_(d, 'q', 'y', stop=200)      # while writing
    check('q is unchanged.' in t.text(), t.text())
    eq(got(d, 'q'), P('old\r'), 'the file is as it was (2)')
    eq(got(d, 'splice.tmp'), None, 'the temporary file is deleted (2)')
    check(t.done and t.closed(), 'closed (2)')

def t_splice_disk_full():
    d = Drive()
    seq(d, 'w', P('old\r'))
    seq(d, 'w01', P('w' * 99 + '\r') * 100)
    d.total_blocks = 50
    orig = d.close
    def close(sa):
        c = d.ch.get(sa)
        orig(sa)
        if c is not None and c.kind == 'SEQW' and d.free_blocks() == 0:
            d.files.pop(c.name, None)
            d.set_err(72, b'DISK FULL')
    d.close = close
    t = splice_(d, 'w', 'y')
    check('72,disk full' in t.text(), t.text())
    eq(got(d, 'w'), P('old\r'), 'the file is as it was')
    check(t.closed(), 'closed')

# ------------------------------------------------------------------ vi64 caches
def vi(d, name, keys=':q{ret}'):
    e = Ed(d, reu=None)
    e.open(name)
    e.keys(keys)
    check(e.exited, 'vi64 quits (%s)' % name)
    return e

def cache_of(name):
    from harness import load_syms
    if len(name) >= 14:
        h = 0
        for c in P(name):
            h = ((h << 1) | (h >> 7)) & 0xff
            h ^= c
        return P(name[:10]) + b'~' + b'%X' % (h >> 4) + b'%X' % (h & 15) + P('.vr')
    return P(name + '.vr')

def t_cache_stale_removed():
    d = Drive()
    seq(d, 'c', lines(6))
    slice_(d, 'c', 3)
    vi(d, 'c01')                          # a clean cache of c01
    check(cache_of('c01') in d.files, 'vi64 made c01.vr')
    seq(d, 'c', P('new one\rnew two\r'))
    slice_(d, 'c', 1, 'y')
    check(cache_of('c01') not in d.files, 'the stale cache is deleted')
    e = Ed(d, reu=None)
    e.open('c01')
    eq(e.rows(1)[0], 'new one', 'vi64 shows the new text')

def t_cache_unsaved_stops():
    d = Drive()
    seq(d, 'u', lines(6))
    slice_(d, 'u', 3)
    vi(d, 'u02', 'ddx:q!{ret}')            # an edit left unsaved in the cache
    before = {k: bytes(v.data) for k, v in d.files.items() if v.type == 'SEQ'}
    t = slice_(d, 'u', 2)
    txt = t.text()
    check('vi64 has unsaved edits in:\n  u02\nopen each in vi64' in txt, txt)
    check(t.done and t.closed(), 'stops, files closed')
    after = {k: bytes(v.data) for k, v in d.files.items() if v.type == 'SEQ'}
    eq(after, before, 'nothing written')
    check(cache_of('u02') in d.files, 'the cache is kept')
    t = splice_(d, 'u')
    check('vi64 has unsaved edits in:\n  u02' in t.text(), 'splice too: %s' % t.text())
    eq(got(d, 'u'), lines(6), 'nothing joined')
    vi(d, 'u02', ':w{ret}:q{ret}')         # saved: both go ahead
    t = splice_(d, 'u', 'y')
    eq(got(d, 'u'), lines(3) + P('ine 5\rline 6\r'), 'joined with the saved edit')

def t_cache_target_of_splice():
    d = Drive()
    seq(d, 'j', P('old\r'))
    vi(d, 'j')                            # clean cache of the target
    seq(d, 'j01', P('new\r'))
    splice_(d, 'j', 'y')
    check(cache_of('j') not in d.files, 'target cache deleted')
    e = Ed(d, reu=None)
    e.open('j')
    eq(e.rows(1)[0], 'new', 'vi64 shows the joined text')
    vi(d, 'j', 'x:q!{ret}')               # unsaved edit in the target
    t = splice_(d, 'j')
    check('unsaved edits in:\n  j\n' in t.text(), t.text())
    eq(got(d, 'j'), P('new\r'), 'not replaced')

def t_cache_long_names():
    d = Drive()
    base = 'chapter-three'                # parts have 15 characters: hashed caches
    seq(d, base, lines(4))
    slice_(d, base, 2)
    vi(d, base + '02')
    cn = cache_of(base + '02')
    check(cn in d.files, 'vi64 made %r: %r' % (cn, names(d)))
    seq(d, base, P('x\r'))
    slice_(d, base, 2, 'y')
    check(cn not in d.files, 'hashed cache name found and deleted')
    eq(got(d, base + '02'), None, 'old part deleted')

def t_cache_foreign_rel_kept():
    d = Drive()
    seq(d, 'v', lines(2))
    seq(d, 'v01', P('old\r'))
    f = DFile('REL', reclen=254)
    f.records = [bytearray(b'not vi64' + bytes(246))]
    d.files[cache_of('v01')] = f
    slice_(d, 'v', 1, 'y')
    check(cache_of('v01') in d.files, 'a REL file that is not a vi64 cache is left alone')
    eq(len(parts_of(d, 'v')), 2, 'sliced')


# ------------------------------------------------------------------ two places
def two():
    d8, d9 = Drive(8), Drive(9)
    d8.total_blocks = d9.total_blocks = 3000
    return d8, d9

def opens(d, sa):
    return [l[2] for l in d.log if l[0] == 'open' and l[1] == sa]

def t_two_slice_to_other_drive():
    d8, d9 = two()
    data = lines(25)
    seq(d8, 'notes', data)
    t = slice_(d8, 'notes', 10, parts='#9', more=[d9])
    eq(names(d8), ['NOTES'], 'nothing new on drive 8')
    eq(len(parts_of(d9, 'notes')), 3, 'three parts on drive 9')
    eq(b''.join(parts_of(d9, 'notes')), data, 'every byte')
    eq(opens(d9, 3)[0], b'@:NOTES01,S,W', 'written on drive 9')
    check(t.done and t.closed(), 'all files closed on both drives')
    txt = t.text()
    check('parts on: #9' in txt and '3 parts: 25 lines' in txt, txt)

def t_two_splice_from_other_drive():
    d8, d9 = two()
    seq(d9, 'notes01', P('one\r'))
    seq(d9, 'notes02', P('two\r'))
    t = splice_(d8, 'notes', parts='#9', more=[d9])
    eq(got(d8, 'notes'), P('one\rtwo\r'), 'joined onto drive 8')
    eq(names(d8), ['NOTES'], 'no splice.tmp left on drive 8')
    eq(names(d9), ['NOTES01', 'NOTES02'], 'parts untouched on drive 9')
    check(opens(d8, 3)[0].startswith(b'@:SPLICE.TMP'), 'splice.tmp next to the file')
    check(t.done and t.closed(), 'closed')

def t_two_roundtrip_and_names():
    d8, d9 = two()
    data = P(''.join('%05d ' % i + 'q' * (i % 50) + '\r' for i in range(2000))) + P('end')
    seq(d8, 'book', data)
    slice_(d8, 'book', 150, parts='#9 1:ch', more=[d9])
    ps = parts_of(d9, 'ch')
    eq(len(ps), 14, 'parts named CH01.. on drive 9')
    eq(opens(d9, 3)[0], b'@1:CH01,S,W', 'with the prefix')
    d8.files.pop(NAME('book'))
    splice_(d8, 'book', parts='#9 1:ch', more=[d9])
    eq(got(d8, 'book'), data, 'splice(slice(x)) == x across two drives')
    # a prefix alone: same drive, another partition, the file's name
    d = Drive()
    seq(d, 'x', lines(4))
    slice_(d, 'x', 2, parts='0:')
    eq(opens(d, 3)[0], b'@0:X01,S,W', 'a prefix alone')
    # nothing typed: next to the file, prefix included
    d = Drive()
    seq(d, 'x', lines(4))
    slice_(d, '2:x', 2)
    eq(opens(d, 3)[0], b'@2:X01,S,W', 'RETURN: the file\'s place')
    # a drive alone: no prefix of the file's
    d8, d9 = two()
    seq(d8, 'x', lines(4))
    slice_(d8, '2:x', 2, parts='#9', more=[d9])
    eq(opens(d9, 3)[0], b'@:X01,S,W', 'another drive: its current partition')

def t_two_long_name_and_self():
    d8, d9 = two()
    seq(d8, 'sixteen-chars-ab', lines(4))
    t = Tool('slice', d8, more=[d9])
    t.keys('sixteen-chars-ab{ret}{ret}')
    check('parts need a shorter name' in t.text(), t.text())
    check(not t.done, 'asks again')
    t.keys('#9 short{ret}2{ret}')
    eq(len(parts_of(d9, 'short')), 2, 'parts under the new name')
    d = Drive()
    seq(d, 'ch01', lines(4))
    t = Tool('slice', d)
    t.keys('ch01{ret}ch{ret}')
    check('the file would be one of its parts.' in t.text(), t.text())
    eq(got(d, 'ch01'), lines(4), 'not touched')
    t.keys('ch{ret}')
    check(t.text().count('one of its parts') == 2, 'asked again')
    t.keys('{ret}2{ret}')
    eq(len(parts_of(d, 'ch01')), 2, 'RETURN: parts CH0101, CH0102')
    d8, d9 = two()
    seq(d8, 'ch01', lines(4))
    slice_(d8, 'ch01', 2, parts='#9 ch', more=[d9])
    eq(len(parts_of(d9, 'ch')), 2, 'the same names on another drive are fine')

def t_two_missing_drive_and_not_found():
    d8, d9 = two()
    seq(d8, 'n', lines(4))
    t = Tool('slice', d8, more=[d9])
    t.keys('n{ret}#10{ret}')
    check('device not present' in t.text(), t.text())
    eq(parts_of(d8, 'n'), [], 'nothing written')
    t.keys('{ret}2{ret}')
    eq(len(parts_of(d8, 'n')), 2, 'RETURN after the error: next to the file')
    check(t.closed(), 'closed')
    d8, d9 = two()
    seq(d8, 'n01', P('a\r'))
    t = splice_(d8, 'n', parts='#9', more=[d9])
    check('n01: not found' in t.text() and not t.done, 'no parts on drive 9: asks again')
    t.keys('{ret}')
    eq(got(d8, 'n'), P('a\r'), 'found next to the file')

def t_two_old_parts_on_parts_drive():
    d8, d9 = two()
    seq(d8, 'n', lines(4))
    seq(d8, 'n05', b'mine\r')
    for i in range(1, 6):
        seq(d9, 'n%02d' % i, b'old\r')
    t = slice_(d8, 'n', 2, 'y', parts='#9', more=[d9])
    check('n01 n02 n03 n04 n05' in t.text(), t.text())
    eq(len(parts_of(d9, 'n')), 2, 'two parts on drive 9')
    eq(got(d9, 'n05'), None, 'old part deleted on drive 9')
    eq(got(d8, 'n05'), b'mine\r', 'drive 8 untouched')

def t_two_caches():
    d8, d9 = two()
    seq(d8, 'c', lines(6))
    slice_(d8, 'c', 3, parts='#9', more=[d9])
    e = Ed(d9, dev=9, reu=None)              # vi64 on drive 9: a clean cache
    e.open('c01'); e.keys(':q{ret}')
    check(cache_of('c01') in d9.files, 'C01.VR on drive 9')
    seq(d8, 'c', P('new\r'))
    slice_(d8, 'c', 1, 'y', parts='#9', more=[d9])
    check(cache_of('c01') not in d9.files, 'stale cache deleted on drive 9')
    e = Ed(d9, dev=9, reu=None)
    e.open('c01'); e.keys('x:q!{ret}')        # unsaved edit on drive 9
    e = Ed(d8, reu=None)
    e.open('c'); e.keys(':q{ret}')            # clean cache of the file on drive 8
    t = splice_(d8, 'c', parts='#9', more=[d9])
    check('unsaved edits in:\n  c01' in t.text(), t.text())
    e = Ed(d9, dev=9, reu=None)
    e.open('c01'); e.keys(':e!{ret}:q{ret}')
    t = splice_(d8, 'c', 'y', parts='#9', more=[d9])
    eq(got(d8, 'c'), P('new\r'), 'joined')
    check(cache_of('c') not in d8.files, 'the file\'s clean cache deleted on drive 8')
    check(cache_of('c01') in d9.files, 'the parts\' caches stay')

def t_two_stop():
    d8, d9 = two()
    seq(d8, 'q', P('old\r'))
    seq(d9, 'q01', P('z' * 39 + '\r') * 1500)
    seq(d9, 'q02', P('z\r'))
    t = splice_(d8, 'q', 'y', stop=200, parts='#9', more=[d9])
    check('q is unchanged.' in t.text(), t.text())
    eq(names(d8), ['Q'], 'splice.tmp deleted on drive 8')
    eq(got(d8, 'q'), P('old\r'), 'unchanged')
    check(t.closed(), 'closed')
    d8, d9 = two()
    seq(d8, 's', P('y' * 40 + '\r') * 2000)
    t = slice_(d8, 's', 900, stop=200, parts='#9', more=[d9])
    check('incomplete' in t.text(), t.text())
    eq(got(d9, 's01'), None, 'the part being written deleted on drive 9')
    check(t.closed(), 'closed (2)')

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
        print('%-36s %s  (%.0fs)' % (t.__name__, 'ok' if len(FAILS) == n else 'FAILED', time.time() - t0))
    print('\n%d failures' % len(FAILS))
    sys.exit(1 if FAILS else 0)
