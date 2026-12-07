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

"""mkd64 - build a 35 track .d64 image.  usage:
   mkd64.py out.d64 "DISK NAME" ID  file.prg:NAME:prg  help.seq:NAME:seq ...
NAME is given in ASCII and stored as PETSCII (letters as unshifted)."""
import sys

SPT = [21] * 17 + [19] * 7 + [18] * 6 + [17] * 5

def offset(t, s):
    return (sum(SPT[:t - 1]) + s) * 256

def petname(s):
    b = bytes(ord(c.upper()) if c.isalpha() else ord(c) for c in s)
    return b[:16].ljust(16, b'\xa0')

class D64:
    def __init__(self):
        self.img = bytearray(683 * 256)
        self.free = {t: set(range(SPT[t - 1])) for t in range(1, 36)}
        self.free[18] -= {0, 1}
        self.dir = []

    def alloc(self, t, s):
        self.free[t].discard(s)

    def chain(self, n):
        """allocate n sectors with interleave 10, avoiding track 18"""
        out = []
        order = [17, 19, 16, 20, 15, 21, 14, 22, 13, 23, 12, 24, 11, 25, 10, 26, 9, 27,
                 8, 28, 7, 29, 6, 30, 5, 31, 4, 32, 3, 33, 2, 34, 1, 35]
        s = 0
        for t in order:
            while self.free[t] and len(out) < n:
                cand = sorted(self.free[t])
                pick = min(cand, key=lambda x: (x - s) % SPT[t - 1])
                self.free[t].discard(pick)
                out.append((t, pick))
                s = (pick + 10) % SPT[t - 1]
            if len(out) == n:
                return out
        raise RuntimeError("disk full")

    def add(self, name, data, ftype):
        n = max(1, (len(data) + 253) // 254)
        secs = self.chain(n)
        for i, (t, s) in enumerate(secs):
            chunk = data[i * 254:(i + 1) * 254]
            o = offset(t, s)
            if i + 1 < n:
                self.img[o] = secs[i + 1][0]
                self.img[o + 1] = secs[i + 1][1]
            else:
                self.img[o] = 0
                self.img[o + 1] = len(chunk) + 1
            self.img[o + 2:o + 2 + len(chunk)] = chunk
        self.dir.append((name, ftype, secs[0], n))

    def finish(self, diskname, did):
        # directory on track 18 from sector 1
        dsecs = [1]
        need = (len(self.dir) + 7) // 8
        s = 1
        while len(dsecs) < need:
            s = (s + 3) % 19
            while s in dsecs or s == 0:
                s = (s + 1) % 19
            dsecs.append(s)
            self.free[18].discard(s)
        for k, ds in enumerate(dsecs):
            o = offset(18, ds)
            if k + 1 < len(dsecs):
                self.img[o] = 18; self.img[o + 1] = dsecs[k + 1]
            else:
                self.img[o] = 0; self.img[o + 1] = 0xff
            for j, ent in enumerate(self.dir[k * 8:(k + 1) * 8]):
                name, ftype, (ft, fs), n = ent
                e = o + j * 32
                self.img[e + 2] = {'prg': 0x82, 'seq': 0x81, 'usr': 0x83}[ftype]
                self.img[e + 3] = ft; self.img[e + 4] = fs
                self.img[e + 5:e + 21] = petname(name)
                self.img[e + 30] = n & 0xff; self.img[e + 31] = n >> 8
        # BAM
        o = offset(18, 0)
        self.img[o:o + 4] = bytes([18, 1, 0x41, 0])
        for t in range(1, 36):
            fr = self.free[t]
            bits = 0
            for s in fr:
                bits |= 1 << s
            p = o + 4 * t
            self.img[p] = len(fr)
            self.img[p + 1] = bits & 0xff
            self.img[p + 2] = (bits >> 8) & 0xff
            self.img[p + 3] = (bits >> 16) & 0xff
        self.img[o + 0x90:o + 0xa0] = petname(diskname)
        self.img[o + 0xa0:o + 0xa2] = b'\xa0\xa0'
        self.img[o + 0xa2:o + 0xa4] = did.upper().encode()[:2].ljust(2, b'0')
        self.img[o + 0xa4] = 0xa0
        self.img[o + 0xa5:o + 0xa7] = b'2A'
        self.img[o + 0xa7:o + 0xab] = b'\xa0' * 4
        return bytes(self.img)


def read_d64(img):
    """list (name, type, data) - used to verify an image"""
    out = []
    t, s = 18, 1
    while t:
        o = offset(t, s)
        for j in range(8):
            e = o + j * 32
            ft = img[e + 2]
            if ft & 0x80:
                name = img[e + 5:e + 21].rstrip(b'\xa0')
                data = bytearray()
                ct, cs = img[e + 3], img[e + 4]
                while ct:
                    so = offset(ct, cs)
                    nt, ns = img[so], img[so + 1]
                    if nt == 0:
                        data += img[so + 2:so + ns + 1]
                    else:
                        data += img[so + 2:so + 256]
                    ct, cs = nt, ns
                out.append((name, ft, bytes(data)))
        t, s = img[o], img[o + 1]
    return out


if __name__ == '__main__':
    out, dname, did = sys.argv[1], sys.argv[2], sys.argv[3]
    d = D64()
    for spec in sys.argv[4:]:
        path, name, ft = spec.split(':')
        d.add(name, open(path, 'rb').read(), ft)
    img = d.finish(dname, did)
    open(out, 'wb').write(img)
    for name, ft, data in read_d64(img):
        print('%-16s %02x %6d bytes' % (name.decode('latin-1'), ft, len(data)))
