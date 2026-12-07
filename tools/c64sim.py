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

"""c64sim - minimal C64 + CBM DOS simulator for testing machine-code programs.

6502 core (documented opcodes), KERNAL jump-table traps, keyboard queue,
screen RAM, and a disk drive model with SEQ and REL files, the command
channel (P, S, I), '@' save-with-replace, and the error channel.
REL semantics modelled on CBM DOS: records are padded with $00, reads return
bytes up to the last non-zero byte (at least one) with EOI on the last byte,
writing beyond the end extends the file with $FF-initialised records, and a
newly created file holds the records of its first block.
"""

class Idle(Exception):
    """Raised when the program waits for a key and the queue is empty."""

class Halt(Exception):
    pass

class CPUError(Exception):
    pass


# ---------------------------------------------------------------- drive
class DFile:
    def __init__(self, ftype, data=b'', reclen=0):
        self.type = ftype          # 'SEQ', 'PRG', 'REL'
        self.data = bytearray(data)
        self.reclen = reclen
        self.records = []          # list of bytearray (REL)


class Channel:
    def __init__(self, kind, name, f=None, mode='r', replace=False, drivepart=b''):
        self.kind = kind           # 'SEQR', 'SEQW', 'REL', 'ERR'
        self.name = name
        self.f = f
        self.mode = mode
        self.replace = replace
        self.drivepart = drivepart
        self.pos = 0
        self.wbuf = bytearray()
        self.rec = 1
        self.rpos = 0
        self.listen_buf = bytearray()


class Drive:
    def __init__(self, devnum=8):
        self.dev = devnum
        self.files = {}
        self.ch = {}
        self.set_err(73, b'cbm dos v2.6 1541 sim', 0, 0)
        self.cmdbuf = bytearray()
        self.errout = None
        self.log = []
        self.stats = {'rel_reads': 0, 'rel_writes': 0, 'cmds': 0, 'dir_reads': 0}
        self.max_records = 65535
        self.total_blocks = 664    # a 1541 disk; set higher for a CMD HD partition
        self.dir_fail = False      # True: "$" opens fail (70, no channel)
        self.busy = 0              # bus requests left that find no device (reset)
        self.full = False          # True: a REL file cannot grow (72, disk full)
        self.enforce_space = False # True: files cannot grow past total_blocks (72, disk full)
        self.max_rel_blocks = None # 720 for a 1571: a REL file's data blocks (52, file too large)
        self.wp = False            # True: REL writes fail (26, write protect on)
        self.reset_attempts = 3
        self.diskname = b'VI64 TEST DISK'
        self.diskid = b'64 2A'

    # error channel
    def set_err(self, code, msg, t=0, s=0):
        self.err = (code, msg, t, s)
        self.errout = None

    def ok(self):
        self.set_err(0, b'ok')

    def err_bytes(self):
        code, msg, t, s = self.err
        return b'%02d,%s,%02d,%02d\r' % (code, msg, t, s)

    # parse "@0:name,s,w"
    def parse_name(self, raw):
        replace = False
        s = bytes(raw)
        if s.startswith(b'@'):
            replace = True
            s = s[1:]
        drivepart = b''
        if b':' in s:
            i = s.index(b':')
            drivepart, s = s[:i], s[i + 1:]
        ftype = None; mode = None; reclen = None
        if b',' in s:
            i = s.index(b',')
            name, rest = s[:i], s[i + 1:]
            if rest[:1].lower() in (b'l', b'\xcc') and len(rest) >= 3 and rest[1:2] == b',':
                ftype = 'REL'; reclen = rest[2]
            else:
                parts = rest.split(b',')
                t = parts[0][:1].lower()
                ftype = {b's': 'SEQ', b'p': 'PRG', b'u': 'USR', b'l': 'REL'}.get(t)
                if len(parts) > 1:
                    mode = parts[1][:1].lower().decode('latin-1')
        else:
            name = s
        return replace, drivepart, name, ftype, mode, reclen

    # directory: blocks per file and the listing LOAD"$" sends
    def blocks(self, f):
        if f.type == 'REL':
            n = len(f.records) * f.reclen
            data = (n + 253) // 254
            return data + (data + 119) // 120   # side sectors
        return max(1, (len(f.data) + 253) // 254)

    def free_blocks(self):
        used = sum(self.blocks(f) for f in self.files.values())
        return max(0, self.total_blocks - used)

    def listing(self, raw):
        pat = raw[1:]
        if b':' in pat:
            pat = pat[pat.index(b':') + 1:]
        if b'=' in pat:
            pat = pat[:pat.index(b'=')]
        def match(name):
            if not pat:
                return True
            for i, c in enumerate(pat):
                if c == 0x2a:
                    return True
                if i >= len(name) or (c != 0x3f and c != name[i]):
                    return False
            return len(name) == len(pat)
        out = bytearray(b'\x01\x04')
        def line(num, text):
            out.extend(b'\x01\x01')
            out.extend(bytes([num & 0xff, num >> 8]))
            out.extend(text)
            out.append(0)
        line(0, b'\x12"' + self.diskname.ljust(16) + b'" ' + self.diskid)
        for name, f in self.files.items():
            if not match(name):
                continue
            n = self.blocks(f)
            pad = b' ' * (3 - len(str(n)))
            q = b'"' + name + b'"'
            line(n, pad + q.ljust(18) + f.type.encode())   # SEQ, REL: unshifted letters
        self.last_free = self.free_blocks()
        line(self.last_free, b'blocks free.'.upper().ljust(25))
        out.extend(b'\x00\x00')
        return bytes(out)

    def open(self, sa, raw):
        self.log.append(('open', sa, bytes(raw)))
        if sa == 15:
            if raw:
                self.command(bytes(raw))
            return
        if sa in self.ch:
            self.close(sa)
        if sa == 0 and raw[:1] == b'$':
            if self.dir_fail:
                self.set_err(70, b'no channel'); self.ch[sa] = Channel('BAD', raw); return
            self.stats['dir_reads'] += 1
            c = Channel('DIR', raw, DFile('PRG', self.listing(bytes(raw))))
            self.ch[sa] = c
            self.ok()
            return
        replace, drivepart, name, ftype, mode, reclen = self.parse_name(raw)
        if any(c in name for c in b'*?'):
            pass
        f = self.files.get(name)
        if sa in (0, 1):
            mode = 'r' if sa == 0 else 'w'
        if ftype == 'REL' or (ftype is None and f is not None and f.type == 'REL' and mode is None):
            if f is None:
                if reclen is None or reclen == 0:
                    self.set_err(62, b'file not found'); self.ch[sa] = Channel('BAD', name); return
                f = DFile('REL', reclen=reclen)
                per_block = max(1, 254 // reclen)
                f.records = [bytearray([0xff] + [0] * (reclen - 1)) for _ in range(per_block)]
                self.files[name] = f
            elif f.type != 'REL':
                self.set_err(64, b'file type mismatch'); self.ch[sa] = Channel('BAD', name); return
            elif reclen is not None and reclen != f.reclen:
                self.set_err(50, b'record not present'); self.ch[sa] = Channel('BAD', name); return
            c = Channel('REL', name, f, drivepart=drivepart)
            c.rec = 1; c.rpos = 0
            self.ch[sa] = c
            self.ok()
            return
        if mode is None:
            mode = 'r'
        if mode == 'r':
            if f is None:
                self.set_err(62, b'file not found'); self.ch[sa] = Channel('BAD', name); return
            if ftype is not None and f.type != ftype:
                self.set_err(64, b'file type mismatch'); self.ch[sa] = Channel('BAD', name); return
            self.ch[sa] = Channel('SEQR', name, f, drivepart=drivepart)
            self.ok()
            return
        if mode in ('w', 'a'):
            if f is not None and mode == 'w' and not replace:
                self.set_err(63, b'file exists'); self.ch[sa] = Channel('BAD', name); return
            c = Channel('SEQW', name, None, mode, replace, drivepart)
            c.ftype = ftype or 'SEQ'
            if mode == 'a' and f is not None:
                c.wbuf = bytearray(f.data)
            self.ch[sa] = c
            self.ok()
            return
        self.set_err(31, b'syntax error')

    def close(self, sa):
        self.log.append(('close', sa))
        if sa == 15:
            # closing the command channel closes everything (CBM DOS behaviour)
            for k in list(self.ch):
                self.close(k)
            return
        c = self.ch.pop(sa, None)
        if c is None:
            return
        if c.kind == 'SEQW':
            data = bytes(c.wbuf)
            if not data:
                data = b'\r'
            nf = DFile(c.ftype, data)
            # the new file is written before the old one goes: both need room
            if self.enforce_space and self.blocks(nf) > self.free_blocks():
                self.set_err(72, b'disk full')
                return
            self.files[c.name] = nf
        if c.kind == 'REL':
            self.flush_rel(c)

    def command(self, cmd):
        self.stats['cmds'] += 1
        self.log.append(('cmd', bytes(cmd)))
        if not cmd:
            return
        op = cmd[0]
        if op in (0x50, 0xd0):  # P
            if len(cmd) < 4:
                self.set_err(31, b'syntax error'); return
            sa = (cmd[1] - 96) & 0x0f
            rec = cmd[2] | (cmd[3] << 8)
            pos = cmd[4] if len(cmd) > 4 else 1
            c = self.ch.get(sa)
            if c is None or c.kind != 'REL':
                self.set_err(70, b'no channel'); return
            self.flush_rel(c)
            if rec == 0: rec = 1
            if pos == 0: pos = 1
            c.rec = rec; c.rpos = pos - 1
            if rec > len(c.f.records):
                self.set_err(50, b'record not present')
            else:
                self.ok()
            return
        if op in (0x53, 0xd3):  # S
            body = cmd[1:]
            if b':' in body:
                body = body[body.index(b':') + 1:]
            body = body.rstrip(b'\r')
            n = 0
            for name in body.split(b','):
                if name in self.files:
                    del self.files[name]; n += 1
            self.set_err(1, b'files scratched', n, 0)
            return
        if op in (0x52, 0xd2):  # R:new=old
            body = cmd[1:].rstrip(b'\r')
            if b':' in body:
                body = body[body.index(b':') + 1:]
            if b'=' not in body:
                self.set_err(34, b'syntax error'); return
            new, old = body.split(b'=', 1)
            if old not in self.files:
                self.set_err(62, b'file not found'); return
            if new in self.files:
                self.set_err(63, b'file exists'); return
            self.files[new] = self.files.pop(old)
            self.ok(); return
        if op == 0x55 and len(cmd) > 1 and cmd[1] in (0x4a, 0x49, 0x3a, 0xca, 0xc9):
            # UJ / UI: drive reset. Open channels are dropped; for a while
            # the drive does not answer on the bus.
            self.ch = {}
            self.busy = self.reset_attempts
            self.set_err(73, b'cbm dos v2.6 1541 sim')
            return
        if op in (0x49, 0x55, 0x56):  # I, U, V
            self.ok(); return
        self.set_err(31, b'syntax error')

    def flush_rel(self, c):
        if c.listen_buf:
            self.write_record(c, bytes(c.listen_buf))
            c.listen_buf = bytearray()

    def write_record(self, c, data):
        f = c.f
        if c.rec > self.max_records:
            self.set_err(52, b'file too large'); return
        if self.full and c.rec > len(f.records):
            self.set_err(72, b'disk full'); return
        if self.max_rel_blocks and (c.rec * f.reclen + 253) // 254 > self.max_rel_blocks:
            self.set_err(52, b'file too large'); return
        if self.enforce_space and c.rec > len(f.records):
            nblocks = (c.rec * f.reclen + 253) // 254
            grown = nblocks + (nblocks + 119) // 120
            if grown - self.blocks(f) > self.free_blocks():
                self.set_err(72, b'disk full'); return
        if self.wp:
            self.set_err(26, b'write protect on'); return
        while len(f.records) < c.rec:
            f.records.append(bytearray([0xff] + [0] * (f.reclen - 1)))
        r = bytearray(f.reclen)
        start = c.rpos
        over = False
        for i, b in enumerate(data):
            if start + i < f.reclen:
                r[start + i] = b
            else:
                over = True
        if start > 0:
            old = f.records[c.rec - 1]
            r[:start] = old[:start]
        f.records[c.rec - 1] = r
        self.stats['rel_writes'] += 1
        if over:
            self.set_err(51, b'overflow in record')
        c.rec += 1; c.rpos = 0

    # bus: listen/talk
    def listen_byte(self, sa, b):
        if sa == 15:
            self.cmdbuf.append(b); return True
        c = self.ch.get(sa)
        if c is None or c.kind == 'BAD':
            return False
        if c.kind == 'SEQW':
            c.wbuf.append(b)
        elif c.kind == 'REL':
            c.listen_buf.append(b)
        else:
            return False
        return True

    def unlisten(self, sa):
        if sa == 15:
            if self.cmdbuf:
                cmd = bytes(self.cmdbuf)
                self.cmdbuf = bytearray()
                self.command(cmd)
            return
        c = self.ch.get(sa)
        if c is not None and c.kind == 'REL':
            self.flush_rel(c)

    def talk_byte(self, sa):
        """returns (byte, eoi, timeout)"""
        if sa == 15:
            if self.errout is None:
                self.errout = bytearray(self.err_bytes())
                self.erri = 0
            b = self.errout[self.erri]; self.erri += 1
            eoi = self.erri >= len(self.errout)
            if eoi:
                self.ok()
            return b, eoi, False
        c = self.ch.get(sa)
        if c is None or c.kind == 'BAD':
            return 0x0d, True, True
        if c.kind in ('SEQR', 'DIR'):
            d = c.f.data
            if c.pos >= len(d):
                return 0x0d, True, True
            b = d[c.pos]; c.pos += 1
            return b, c.pos >= len(d), False
        if c.kind == 'REL':
            f = c.f
            if c.rec > len(f.records):
                self.set_err(50, b'record not present')
                return 0x0d, True, False
            r = f.records[c.rec - 1]
            last = len(r) - 1
            while last > 0 and r[last] == 0:
                last -= 1
            if c.rpos == 0:
                self.stats['rel_reads'] += 1
            if c.rpos > last:
                # reading past the data: DOS moves on to next record
                c.rec += 1; c.rpos = 0
                return self.talk_byte(sa)
            b = r[c.rpos]; c.rpos += 1
            eoi = c.rpos > last
            if eoi:
                c.rec += 1; c.rpos = 0
            return b, eoi, False
        return 0x0d, True, True

    # helpers for tests
    def put_seq(self, name, data):
        self.files[name] = DFile('SEQ', data)

    def get(self, name):
        f = self.files.get(name)
        return None if f is None else (bytes(f.data) if f.type != 'REL' else f)


# ---------------------------------------------------------------- machine
TRAPS = {}

def trap(addr):
    def deco(fn):
        TRAPS[addr] = fn.__name__
        return fn
    return deco


class C64:
    def __init__(self, drive=None, reu_size=None):
        self.mem = bytearray(65536)
        self.a = self.x = self.y = 0
        self.sp = 0xff
        self.pc = 0
        self.c = self.z = self.i = self.d = self.v = self.n = 0
        self.cycles = 0
        self.next_jiffy = 16667
        self.keys = []
        self.empty_getin = 0
        self.drive = drive or Drive()
        self.extra_drives = {}
        self.lfs = {}        # lfn -> (dev, sa)
        self.inp = None      # lfn or None (keyboard)
        self.out = None
        self.out_sent = False
        self.setlfs = (0, 0, 0)
        self.setnam = b''
        self.stop_pressed = False
        self.lowercase = False
        self.instr_count = 0
        self.mem[0x0286] = 14
        self.mem[0x01] = 0x37
        # KERNAL ROM at $E000 while HIRAM is set: reads see ROM_BYTE, writes
        # go to the RAM underneath (kept in self.hiram)
        self.hiram = bytearray(0x2000)
        self.kernal_in = True
        # I/O at $D000 while HIRAM or LORAM is set; with both clear the RAM
        # underneath shows instead (reads and writes). The area not shown is
        # kept in self.ioram (RAM) or self.ioimg (the I/O registers).
        self.ioram = bytearray(0x1000)
        self.ioimg = None
        self.io_in = True
        self.mem[0xe000:0x10000] = bytes([ROM_BYTE]) * 0x2000
        # open I/O2 area reads as $FF unless a REU answers
        self.mem[0xdf00:0xe000] = b'\xff' * 0x100
        self.reu = bytearray(reu_size) if reu_size else None
        self.reu_regs = [0x10, 0x10, 0, 0, 0, 0, 0xf8, 0xff, 0xff, 0x1f, 0x3f]
        self.reu_xfers = 0
        if self.reu is not None:
            self.mem[0xdf00:0xdf0b] = bytes(self.reu_regs)
        self.mem[0xba] = 8
        self.scr_cursor = 0
        for addr, name in TRAPS.items():
            pass

    # ---- memory
    def rd(self, a):
        return self.mem[a]

    def wr(self, a, v):
        self.mem[a] = v & 0xff

    # ---- stores that need special handling ($00/$01, I/O2, $E000-$FFFF)
    def store(self, a, v):
        v &= 0xff
        if a == 1:
            self.mem[1] = v
            io = bool(v & 3)
            if io != self.io_in:
                if io:
                    self.ioram[:] = self.mem[0xd000:0xe000]
                    self.mem[0xd000:0xe000] = self.ioimg
                else:
                    self.ioimg = bytes(self.mem[0xd000:0xe000])
                    self.mem[0xd000:0xe000] = self.ioram
                self.io_in = io
            vis = bool(v & 2)
            if vis != self.kernal_in:
                if vis:
                    self.hiram[:] = self.mem[0xe000:0x10000]
                    self.mem[0xe000:0x10000] = bytes([ROM_BYTE]) * 0x2000
                else:
                    self.mem[0xe000:0x10000] = self.hiram
                self.kernal_in = vis
            return
        if 0xdf00 <= a < 0xe000 and self.io_in:
            if self.reu is not None and a <= 0xdf0a:
                self.reu_write(a - 0xdf00, v)
            return
        if a >= 0xe000:
            if self.kernal_in:
                self.hiram[a - 0xe000] = v
            else:
                self.mem[a] = v
            return
        self.mem[a] = v

    def c64_read(self, a):
        return self.mem[a]

    def under_io(self, a, n):
        """n bytes of the RAM under the I/O area from address a."""
        if self.io_in:
            return bytes(self.ioram[a - 0xd000:a - 0xd000 + n])
        return bytes(self.mem[a:a + n])

    def under_kernal(self, a, n):
        """n bytes of the RAM under the KERNAL ROM from address a."""
        if self.kernal_in:
            return bytes(self.hiram[a - 0xe000:a - 0xe000 + n])
        return bytes(self.mem[a:a + n])

    def reu_write(self, r, v):
        regs = self.reu_regs
        if r == 0:
            return
        regs[r] = v
        if r == 6:
            regs[6] = v | 0xf8 if len(self.reu) <= 0x80000 else v
        self.mem[0xdf00 + r] = regs[r]
        if r == 1 and (v & 0x80):
            if not (v & 0x10):
                raise CPUError("REU transfer waits for $FF00 - not supported")
            self.reu_dma(v & 3, bool(v & 0x20))

    def reu_dma(self, kind, autoload):
        regs = self.reu_regs
        ca = regs[2] | (regs[3] << 8)
        ra = regs[4] | (regs[5] << 8) | ((regs[6] & 0xff) << 16)
        n = regs[7] | (regs[8] << 8)
        if n == 0:
            n = 0x10000
        fixc = regs[10] & 0x80
        fixr = regs[10] & 0x40
        size = len(self.reu)
        reu = self.reu
        for i in range(n):
            rr = ra % size
            if kind == 0:
                reu[rr] = self.c64_read(ca)
            elif kind == 1:
                self.store(ca, reu[rr])
            else:
                raise CPUError("REU swap/verify not modelled")
            if not fixc:
                ca = (ca + 1) & 0xffff
            if not fixr:
                ra = (ra + 1) & 0xffffff
        self.cycles += n
        self.reu_xfers += 1
        if not autoload:
            regs[2] = ca & 0xff; regs[3] = ca >> 8
            regs[4] = ra & 0xff; regs[5] = (ra >> 8) & 0xff; regs[6] = (ra >> 16) & 0xff
            regs[7] = 1; regs[8] = 0
        regs[0] = 0x50
        for r in range(11):
            self.mem[0xdf00 + r] = regs[r]

    def load_prg(self, data):
        addr = data[0] | (data[1] << 8)
        self.mem[addr:addr + len(data) - 2] = data[2:]
        return addr

    # ---- stack
    def push(self, v):
        self.mem[0x100 + self.sp] = v & 0xff
        self.sp = (self.sp - 1) & 0xff

    def pull(self):
        self.sp = (self.sp + 1) & 0xff
        return self.mem[0x100 + self.sp]

    def get_p(self):
        return (self.n << 7) | (self.v << 6) | 0x20 | (self.d << 3) | (self.i << 2) | (self.z << 1) | self.c

    def set_p(self, p):
        self.n = (p >> 7) & 1; self.v = (p >> 6) & 1; self.d = (p >> 3) & 1
        self.i = (p >> 2) & 1; self.z = (p >> 1) & 1; self.c = p & 1

    def nz(self, v):
        self.n = (v >> 7) & 1
        self.z = 1 if v == 0 else 0
        return v

    # ---- run
    def sys(self, addr, max_instr=50_000_000):
        """JSR to addr with a return to a halt address."""
        # push $FF,$FD so the final RTS lands on $FFFE, which run() treats as halt
        self.push(0xff); self.push(0xfd)
        self.pc = addr
        self.halted = False
        return self.run(max_instr)

    def resume(self, max_instr=50_000_000):
        return self.run(max_instr)

    def run(self, max_instr):
        mem = self.mem
        limit = self.instr_count + max_instr
        while True:
            pc = self.pc
            if pc >= 0xff00:
                if pc == 0xfffe:
                    raise Halt()
                name = TRAPS.get(pc)
                if name is not None:
                    getattr(self, name)()
                    for r in CLOBBER.get(name, ()):
                        setattr(self, r, 0xa5)
                    # RTS
                    lo = self.pull(); hi = self.pull()
                    self.pc = ((hi << 8) | lo) + 1
                    self.cycles += 30
                    continue
            if self.instr_count >= limit:
                raise CPUError("instruction limit reached at $%04x" % pc)
            op = mem[pc]
            self.instr_count += 1
            self.step(op)
            if self.cycles >= self.next_jiffy:
                self.next_jiffy += 16667
                j = (mem[0xa0] << 16 | mem[0xa1] << 8 | mem[0xa2]) + 1
                mem[0xa0] = (j >> 16) & 0xff; mem[0xa1] = (j >> 8) & 0xff; mem[0xa2] = j & 0xff

    # addressing helpers
    def imm(self):
        a = self.pc + 1; self.pc += 2; return a
    def zp(self):
        a = self.mem[self.pc + 1]; self.pc += 2; return a
    def zpx(self):
        a = (self.mem[self.pc + 1] + self.x) & 0xff; self.pc += 2; return a
    def zpy(self):
        a = (self.mem[self.pc + 1] + self.y) & 0xff; self.pc += 2; return a
    def ab(self):
        m = self.mem; a = m[self.pc + 1] | (m[self.pc + 2] << 8); self.pc += 3; return a
    def abx(self):
        m = self.mem; a = ((m[self.pc + 1] | (m[self.pc + 2] << 8)) + self.x) & 0xffff; self.pc += 3; return a
    def aby(self):
        m = self.mem; a = ((m[self.pc + 1] | (m[self.pc + 2] << 8)) + self.y) & 0xffff; self.pc += 3; return a
    def inx(self):
        m = self.mem; z = (m[self.pc + 1] + self.x) & 0xff; self.pc += 2
        return m[z] | (m[(z + 1) & 0xff] << 8)
    def iny(self):
        m = self.mem; z = m[self.pc + 1]; self.pc += 2
        return ((m[z] | (m[(z + 1) & 0xff] << 8)) + self.y) & 0xffff

    def adc(self, v):
        if self.d: raise CPUError("decimal mode not supported at $%04x" % self.pc)
        r = self.a + v + self.c
        self.v = 1 if (~(self.a ^ v) & (self.a ^ r) & 0x80) else 0
        self.c = 1 if r > 0xff else 0
        self.a = self.nz(r & 0xff)

    def sbc(self, v):
        self.adc(v ^ 0xff)

    def cmp(self, r, v):
        t = r - v
        self.c = 1 if t >= 0 else 0
        self.nz(t & 0xff)

    def branch(self, cond):
        off = self.mem[self.pc + 1]
        self.pc += 2
        if cond:
            if off >= 0x80: off -= 0x100
            self.pc = (self.pc + off) & 0xffff
            self.cycles += 1

    def step(self, op):
        m = self.mem
        self.cycles += 3
        g = OPTAB.get(op)
        if g is None:
            raise CPUError("illegal opcode $%02x at $%04x" % (op, self.pc))
        g(self)

    # ---------------------------------------------------- KERNAL traps
    def k_setlfs(self):
        self.setlfs = (self.a, self.x, self.y)

    def k_setnam(self):
        ln = self.a; p = self.x | (self.y << 8)
        self.setnam = bytes(self.mem[p:p + ln])

    # more than one drive on the bus: self.drive is the first, add_drive()
    # puts others on it; everything is routed by device number
    def add_drive(self, d):
        self.extra_drives[d.dev] = d
        return d

    def drv(self, dev):
        if dev == self.drive.dev:
            return self.drive
        return self.extra_drives.get(dev)

    def busy(self, dev):
        """the drive is resetting: no answer on the bus"""
        d = self.drv(dev)
        if d is not None and d.busy > 0:
            d.busy -= 1
            self.mem[0x90] |= 0x80
            self.a = 5; self.c = 1
            return True
        return False

    def k_open(self):
        lfn, dev, sa = self.setlfs
        if lfn in self.lfs:
            self.a = 2; self.c = 1; return
        if len(self.lfs) >= 10:
            self.a = 1; self.c = 1; return
        if dev >= 4 and (self.setnam or sa == 15):
            self.mem[0x90] = 0
            if self.busy(dev):
                self.lfs[lfn] = (dev, sa)       # the real KERNAL keeps the entry
                return
        if dev >= 4:
            self.mem[0x90] = 0
            if self.drv(dev) is None:
                if self.setnam:
                    self.mem[0x90] = 0x80
                    self.a = 5; self.c = 1; return
            self.lfs[lfn] = (dev, sa)
            if self.drv(dev) is not None and (self.setnam or sa == 15):
                self.drv(dev).open(sa, self.setnam)
        else:
            self.lfs[lfn] = (dev, sa)
        self.c = 0

    def k_close(self):
        lfn = self.a
        f = self.lfs.pop(lfn, None)
        if f and self.drv(f[0]) is not None:
            self.drv(f[0]).close(f[1])
        self.c = 0

    def k_chkin(self):
        f = self.lfs.get(self.x)
        if f is None:
            self.a = 3; self.c = 1; return
        if f[0] >= 4 and self.drv(f[0]) is None:
            self.mem[0x90] |= 0x80; self.a = 5; self.c = 1; return
        if self.busy(f[0]):
            return
        self.inp = self.x; self.c = 0

    def k_chkout(self):
        f = self.lfs.get(self.x)
        if f is None:
            self.a = 3; self.c = 1; return
        if f[0] >= 4 and self.drv(f[0]) is None:
            self.mem[0x90] |= 0x80; self.a = 5; self.c = 1; return
        if self.busy(f[0]):
            return
        self.out = self.x; self.c = 0

    def k_clrchn(self):
        if self.out is not None:
            dev, sa = self.lfs.get(self.out, (0, 0))
            if self.drv(dev) is not None:
                self.drv(dev).unlisten(sa)
        self.out = None
        self.inp = None

    def k_chrin(self):
        if self.inp is None:
            raise CPUError("CHRIN from keyboard not supported")
        dev, sa = self.lfs[self.inp]
        if self.mem[0x90] != 0:
            self.a = 0x0d; self.c = 0; self.nz(self.a); return
        b, eoi, to = self.drv(dev).talk_byte(sa)
        st = 0
        if eoi: st |= 0x40
        if to: st |= 0x02
        self.mem[0x90] |= st
        self.a = b; self.c = 0; self.nz(b)

    def k_chrout(self):
        if self.out is None:
            self.screen_out(self.a)
        else:
            dev, sa = self.lfs[self.out]
            if not self.drv(dev).listen_byte(sa, self.a):
                pass
        self.c = 0

    def k_getin(self):
        if self.inp is not None:
            raise CPUError("GETIN with serial input selected at $%04x" % self.peek_ret())
        if self.keys:
            k = self.keys.pop(0)
            self.mem[0xc6] = min(len(self.keys), 10)
            if k == 'STOP':
                self.stop_pressed = True
                k = 0x03
            self.a = k
            self.empty_getin = 0
        else:
            self.a = 0
            self.empty_getin += 1
            if self.empty_getin > getattr(self, 'idle_limit', 3000):
                self.empty_getin = 0
                # pc is still $FFE4 with the return address stacked, so
                # resume() simply re-enters GETIN
                raise Idle()
        self.nz(self.a); self.c = 0

    def peek_ret(self):
        lo = self.mem[0x100 + ((self.sp + 1) & 0xff)]
        hi = self.mem[0x100 + ((self.sp + 2) & 0xff)]
        return ((hi << 8) | lo) + 1

    def k_readst(self):
        self.a = self.mem[0x90]; self.nz(self.a)

    def k_stop(self):
        if self.stop_pressed:
            self.stop_pressed = False
            self.z = 1; self.a = 0x7f
        else:
            self.z = 0; self.a = 0xff

    def k_plot(self):
        if self.c:
            self.x = self.scr_cursor // 40; self.y = self.scr_cursor % 40
        else:
            self.scr_cursor = self.x * 40 + self.y

    def screen_out(self, ch):
        if ch == 0x93:
            for i in range(1000):
                self.mem[0x400 + i] = 0x20
                self.mem[0xd800 + i] = self.mem[0x286]
            self.scr_cursor = 0
        elif ch == 0x0e:
            self.lowercase = True
        elif ch == 0x8e:
            self.lowercase = False
        elif ch == 0x0d:
            self.scr_cursor = (self.scr_cursor // 40 + 1) * 40
        elif ch == 0x14:
            if self.scr_cursor > 0:
                self.scr_cursor -= 1
                self.mem[0x400 + self.scr_cursor] = 0x20
        elif ch in (0x08, 0x09, 0x12, 0x92):
            pass
        else:
            from_p = P2S[ch]
            if self.scr_cursor >= 1000:
                self.mem[0x400:0x400 + 960] = self.mem[0x428:0x428 + 960]
                self.mem[0x400 + 960:0x400 + 1000] = b' ' * 40
                self.scr_cursor -= 40
            self.mem[0x400 + self.scr_cursor] = from_p
            self.scr_cursor += 1

    # ---- test helpers
    def screen_lines(self):
        out = []
        for r in range(25):
            row = self.mem[0x400 + 40 * r:0x400 + 40 * r + 40]
            out.append(''.join(S2A(c) for c in row))
        return out

    def screen_plain(self, row):
        out = ''
        for c in self.mem[0x400 + 40 * row:0x400 + 40 * row + 40]:
            ch = S2A(c & 0x7f)
            out += ch
        return out

    def screen_text(self):
        return '\n'.join(self.screen_lines())

    def type(self, s):
        """queue keys; str chars converted ASCII->PETSCII (lowercase mode)."""
        for ch in s:
            self.keys.append(A2P(ch))

    def key(self, *codes):
        self.keys.extend(codes)


KTAB = {0xffba: 'k_setlfs', 0xffbd: 'k_setnam', 0xffc0: 'k_open', 0xffc3: 'k_close',
        0xffc6: 'k_chkin', 0xffc9: 'k_chkout', 0xffcc: 'k_clrchn', 0xffcf: 'k_chrin',
        0xffd2: 'k_chrout', 0xffe4: 'k_getin', 0xffb7: 'k_readst', 0xffe1: 'k_stop',
        0xfff0: 'k_plot'}
TRAPS.update(KTAB)
ROM_BYTE = 0xaa          # what code sees when it reads $E000+ with the KERNAL in
# registers the real KERNAL routines may change (besides their results)
CLOBBER = {'k_chrin': ('x',), 'k_chkin': ('x',), 'k_chkout': ('x',), 'k_clrchn': ('x',),
           'k_getin': ('x', 'y'), 'k_open': ('x', 'y'), 'k_close': ('x', 'y'), 'k_stop': ('x',)}


def A2P(ch):
    """ASCII char -> PETSCII as typed on a C64 in lowercase mode."""
    c = ord(ch)
    if 0x61 <= c <= 0x7a: return c - 0x20
    if 0x41 <= c <= 0x5a: return c + 0x80
    if ch == '\n': return 0x0d
    if ch == '_': return 0xa4
    return c


def mk_p2s():
    t = []
    for c in range(256):
        if c < 0x20: s = c + 0x80
        elif c < 0x40: s = c
        elif c < 0x60: s = c - 0x40
        elif c < 0x80: s = c - 0x20
        elif c < 0xa0: s = c + 0x40
        elif c < 0xc0: s = c - 0x40
        elif c < 0xff: s = c - 0x80
        else: s = 0x5e
        t.append(s)
    return t

P2S = mk_p2s()


def S2A(c):
    """screen code (lowercase charset) -> printable ASCII approximation."""
    rev = c & 0x80
    c &= 0x7f
    if c == 0: ch = '@'
    elif 1 <= c <= 26: ch = chr(c + 0x60)
    elif c < 0x20: ch = '[\\]^_'[c - 27] if c >= 27 else '?'
    elif c < 0x40: ch = chr(c)
    elif c == 0x40: ch = '-'
    elif 0x41 <= c <= 0x5a: ch = chr(c)
    else: ch = '#'
    if rev:
        ch = {'@': 'Ā'}.get(ch, ch)
        return '\x1b' + ch if False else ('{%s}' % ch if ch != ' ' else '█')
    return ch


# ---------------------------------------------------------------- opcode table
def build_optab():
    T = {}
    def ld(reg, mode):
        def f(s):
            a = mode(s); v = s.mem[a]
            setattr(s, reg, v); s.nz(v)
        return f
    def st(reg, mode):
        def f(s):
            a = mode(s)
            if a < 2 or a >= 0xdf00:
                s.store(a, getattr(s, reg))
            else:
                s.mem[a] = getattr(s, reg)
        return f
    def alu(fn, mode):
        def f(s):
            a = mode(s); fn(s, s.mem[a])
        return f
    def o_and(s, v): s.a = s.nz(s.a & v)
    def o_ora(s, v): s.a = s.nz(s.a | v)
    def o_eor(s, v): s.a = s.nz(s.a ^ v)
    def o_adc(s, v): s.adc(v)
    def o_sbc(s, v): s.sbc(v)
    def o_cmp(s, v): s.cmp(s.a, v)
    def o_cpx(s, v): s.cmp(s.x, v)
    def o_cpy(s, v): s.cmp(s.y, v)
    def o_bit(s, v):
        s.z = 1 if (s.a & v) == 0 else 0
        s.n = (v >> 7) & 1; s.v = (v >> 6) & 1
    modes = {'imm': C64.imm, 'zp': C64.zp, 'zpx': C64.zpx, 'zpy': C64.zpy, 'abs': C64.ab,
             'absx': C64.abx, 'absy': C64.aby, 'indx': C64.inx, 'indy': C64.iny}
    import sys, os
    sys.path.insert(0, os.path.dirname(__file__))
    from acmelite import OPS
    alus = {'and': o_and, 'ora': o_ora, 'eor': o_eor, 'adc': o_adc, 'sbc': o_sbc,
            'cmp': o_cmp, 'cpx': o_cpx, 'cpy': o_cpy, 'bit': o_bit}
    for mn, ms in OPS.items():
        for md, op in ms.items():
            if mn in ('lda', 'ldx', 'ldy'):
                T[op] = ld(mn[2], modes[md])
            elif mn in ('sta', 'stx', 'sty'):
                T[op] = st(mn[2], modes[md])
            elif mn in alus:
                T[op] = alu(alus[mn], modes[md])
    # read-modify-write
    def rmw(fn, mode):
        if mode is None:
            def f(s):
                s.pc += 1; s.a = fn(s, s.a)
        else:
            def f(s):
                a = mode(s)
                v = fn(s, s.mem[a])
                if a < 2 or a >= 0xdf00:
                    s.store(a, v)
                else:
                    s.mem[a] = v
        return f
    def asl(s, v): s.c = (v >> 7) & 1; return s.nz((v << 1) & 0xff)
    def lsr(s, v): s.c = v & 1; return s.nz(v >> 1)
    def rol(s, v):
        r = ((v << 1) | s.c) & 0xff; s.c = (v >> 7) & 1; return s.nz(r)
    def ror(s, v):
        r = (v >> 1) | (s.c << 7); s.c = v & 1; return s.nz(r)
    def inc(s, v): return s.nz((v + 1) & 0xff)
    def dec(s, v): return s.nz((v - 1) & 0xff)
    for mn, fn in (('asl', asl), ('lsr', lsr), ('rol', rol), ('ror', ror), ('inc', inc), ('dec', dec)):
        for md, op in OPS[mn].items():
            T[op] = rmw(fn, None if md == 'acc' else modes[md])
    # branches
    br = {'bcc': lambda s: not s.c, 'bcs': lambda s: s.c, 'beq': lambda s: s.z, 'bne': lambda s: not s.z,
          'bmi': lambda s: s.n, 'bpl': lambda s: not s.n, 'bvc': lambda s: not s.v, 'bvs': lambda s: s.v}
    for mn, cond in br.items():
        T[OPS[mn]['rel']] = (lambda cond: lambda s: s.branch(cond(s)))(cond)
    def imp(fn):
        def f(s):
            s.pc += 1; fn(s)
        return f
    def tax(s): s.x = s.nz(s.a)
    def tay(s): s.y = s.nz(s.a)
    def txa(s): s.a = s.nz(s.x)
    def tya(s): s.a = s.nz(s.y)
    def tsx(s): s.x = s.nz(s.sp)
    def txs(s): s.sp = s.x
    def inx_(s): s.x = s.nz((s.x + 1) & 0xff)
    def iny_(s): s.y = s.nz((s.y + 1) & 0xff)
    def dex(s): s.x = s.nz((s.x - 1) & 0xff)
    def dey(s): s.y = s.nz((s.y - 1) & 0xff)
    def pha(s): s.push(s.a)
    def pla(s): s.a = s.nz(s.pull())
    def php(s): s.push(s.get_p() | 0x10)
    def plp(s): s.set_p(s.pull())
    def clc(s): s.c = 0
    def sec(s): s.c = 1
    def cli(s): s.i = 0
    def sei(s): s.i = 1
    def cld(s): s.d = 0
    def sed(s): s.d = 1
    def clv(s): s.v = 0
    def nop(s): pass
    def rts(s):
        lo = s.pull(); hi = s.pull(); s.pc = (((hi << 8) | lo) + 1) & 0xffff
    def rti(s):
        s.set_p(s.pull()); lo = s.pull(); hi = s.pull(); s.pc = (hi << 8) | lo
    def brk(s):
        raise CPUError("BRK at $%04x" % (s.pc - 1))
    for nm, fn in (('tax', tax), ('tay', tay), ('txa', txa), ('tya', tya), ('tsx', tsx), ('txs', txs),
                   ('inx', inx_), ('iny', iny_), ('dex', dex), ('dey', dey), ('pha', pha), ('pla', pla),
                   ('php', php), ('plp', plp), ('clc', clc), ('sec', sec), ('cli', cli), ('sei', sei),
                   ('cld', cld), ('sed', sed), ('clv', clv), ('nop', nop), ('brk', brk)):
        T[OPS[nm]['imp']] = imp(fn)
    T[0x60] = rts
    T[0x40] = rti
    def jmp_abs(s):
        m = s.mem; s.pc = m[s.pc + 1] | (m[s.pc + 2] << 8)
    def jmp_ind(s):
        m = s.mem; p = m[s.pc + 1] | (m[s.pc + 2] << 8)
        p2 = (p & 0xff00) | ((p + 1) & 0xff)
        s.pc = m[p] | (m[p2] << 8)
    def jsr(s):
        m = s.mem; t = m[s.pc + 1] | (m[s.pc + 2] << 8)
        r = s.pc + 2
        s.push(r >> 8); s.push(r & 0xff)
        s.pc = t
        s.cycles += 3
    T[0x4c] = jmp_abs; T[0x6c] = jmp_ind; T[0x20] = jsr
    return T

OPTAB = build_optab()
