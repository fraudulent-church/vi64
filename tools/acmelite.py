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

"""acmelite - a small multi-pass 6502 assembler for a subset of ACME syntax.

Supported: labels (col 0, optional ':'), NAME = expr, * = expr, !zone/!zn with
.local labels, anonymous -/+ labels, !byte/!by/!8, !word/!wo/!16, !fill/!fi,
!pet, !text/!tx, !scr, !to, !cpu (ignored), !align.
Expressions: $hex %bin dec 'c', unary - < > ~, * / % + - << >> & | ^ (xor), ().
Usage: acmelite.py src.asm out.prg [symfile]
"""
import re, sys

OPS = {
 'adc':{'imm':0x69,'zp':0x65,'zpx':0x75,'abs':0x6d,'absx':0x7d,'absy':0x79,'indx':0x61,'indy':0x71},
 'and':{'imm':0x29,'zp':0x25,'zpx':0x35,'abs':0x2d,'absx':0x3d,'absy':0x39,'indx':0x21,'indy':0x31},
 'asl':{'acc':0x0a,'zp':0x06,'zpx':0x16,'abs':0x0e,'absx':0x1e},
 'bcc':{'rel':0x90},'bcs':{'rel':0xb0},'beq':{'rel':0xf0},'bmi':{'rel':0x30},
 'bne':{'rel':0xd0},'bpl':{'rel':0x10},'bvc':{'rel':0x50},'bvs':{'rel':0x70},
 'bit':{'zp':0x24,'abs':0x2c},
 'brk':{'imp':0x00},'clc':{'imp':0x18},'cld':{'imp':0xd8},'cli':{'imp':0x58},'clv':{'imp':0xb8},
 'cmp':{'imm':0xc9,'zp':0xc5,'zpx':0xd5,'abs':0xcd,'absx':0xdd,'absy':0xd9,'indx':0xc1,'indy':0xd1},
 'cpx':{'imm':0xe0,'zp':0xe4,'abs':0xec},'cpy':{'imm':0xc0,'zp':0xc4,'abs':0xcc},
 'dec':{'zp':0xc6,'zpx':0xd6,'abs':0xce,'absx':0xde},
 'dex':{'imp':0xca},'dey':{'imp':0x88},
 'eor':{'imm':0x49,'zp':0x45,'zpx':0x55,'abs':0x4d,'absx':0x5d,'absy':0x59,'indx':0x41,'indy':0x51},
 'inc':{'zp':0xe6,'zpx':0xf6,'abs':0xee,'absx':0xfe},
 'inx':{'imp':0xe8},'iny':{'imp':0xc8},
 'jmp':{'abs':0x4c,'ind':0x6c},'jsr':{'abs':0x20},
 'lda':{'imm':0xa9,'zp':0xa5,'zpx':0xb5,'abs':0xad,'absx':0xbd,'absy':0xb9,'indx':0xa1,'indy':0xb1},
 'ldx':{'imm':0xa2,'zp':0xa6,'zpy':0xb6,'abs':0xae,'absy':0xbe},
 'ldy':{'imm':0xa0,'zp':0xa4,'zpx':0xb4,'abs':0xac,'absx':0xbc},
 'lsr':{'acc':0x4a,'zp':0x46,'zpx':0x56,'abs':0x4e,'absx':0x5e},
 'nop':{'imp':0xea},
 'ora':{'imm':0x09,'zp':0x05,'zpx':0x15,'abs':0x0d,'absx':0x1d,'absy':0x19,'indx':0x01,'indy':0x11},
 'pha':{'imp':0x48},'php':{'imp':0x08},'pla':{'imp':0x68},'plp':{'imp':0x28},
 'rol':{'acc':0x2a,'zp':0x26,'zpx':0x36,'abs':0x2e,'absx':0x3e},
 'ror':{'acc':0x6a,'zp':0x66,'zpx':0x76,'abs':0x6e,'absx':0x7e},
 'rti':{'imp':0x40},'rts':{'imp':0x60},
 'sbc':{'imm':0xe9,'zp':0xe5,'zpx':0xf5,'abs':0xed,'absx':0xfd,'absy':0xf9,'indx':0xe1,'indy':0xf1},
 'sec':{'imp':0x38},'sed':{'imp':0xf8},'sei':{'imp':0x78},
 'sta':{'zp':0x85,'zpx':0x95,'abs':0x8d,'absx':0x9d,'absy':0x99,'indx':0x81,'indy':0x91},
 'stx':{'zp':0x86,'zpy':0x96,'abs':0x8e},'sty':{'zp':0x84,'zpx':0x94,'abs':0x8c},
 'tax':{'imp':0xaa},'tay':{'imp':0xa8},'tsx':{'imp':0xba},'txa':{'imp':0x8a},'txs':{'imp':0x9a},'tya':{'imp':0x98},
}

class AsmError(Exception):
    pass

class Undef(Exception):
    pass

def pet(s):
    out = []
    for ch in s:
        c = ord(ch)
        if 0x41 <= c <= 0x5a: c |= 0x80
        elif 0x61 <= c <= 0x7a: c -= 0x20
        out.append(c)
    return out

def scr(s):
    out = []
    for c in pet(s):
        if c < 0x20: c += 0x80
        elif c < 0x40: pass
        elif c < 0x60: c -= 0x40
        elif c < 0x80: c -= 0x20
        elif c < 0xa0: c += 0x40
        elif c < 0xc0: c -= 0x40
        elif c < 0xff: c -= 0x80
        else: c = 0x5e
        out.append(c)
    return out

TOK = re.compile(r"\s*(?:(\$[0-9a-fA-F]+)|(%[01]+)|(\d+)|('(?:[^']|'')')|(<<|>>|[-+*/%&|^~()<>!])|([A-Za-z_.@][A-Za-z0-9_.@]*)|(\*))")

class Assembler:
    def __init__(self):
        self.syms = {}
        self.anon = {}   # (sign, depth) -> list of (lineno, addr)

    def lookup(self, name, lineno):
        if name.startswith('.') or name.startswith('@'):
            name = self.zone + name
        if name in self.syms and self.syms[name] is not None:
            return self.syms[name]
        raise Undef(name)

    def anon_ref(self, tok, lineno):
        sign = tok[0]; depth = len(tok)
        lst = self.anon.get((sign, depth), [])
        if sign == '-':
            best = None
            for ln, addr in lst:
                if ln <= lineno: best = addr
            if best is None: raise Undef(tok)
            return best
        else:
            for ln, addr in lst:
                if ln > lineno: return addr
            raise Undef(tok)

    def expr(self, s, lineno):
        s = s.strip()
        if re.fullmatch(r'[-+]+', s):
            return self.anon_ref(s, lineno)
        toks = []
        pos = 0
        while pos < len(s):
            if s[pos].isspace():
                pos += 1; continue
            m = TOK.match(s, pos)
            if not m or m.end() == pos:
                raise AsmError("bad expression: %r" % s)
            pos = m.end()
            toks.append(m)
        self.toks = toks; self.ti = 0; self.ln = lineno
        v = self.p_or()
        if self.ti != len(toks):
            raise AsmError("junk in expression: %r" % s)
        return v

    def peek(self):
        if self.ti < len(self.toks):
            m = self.toks[self.ti]
            return m.group(5) or m.group(7)
        return None

    def p_or(self):
        v = self.p_xor()
        while self.peek() == '|':
            self.ti += 1; v = v | self.p_xor()
        return v
    def p_xor(self):
        v = self.p_and()
        while self.peek() == '^':
            self.ti += 1; v = v ^ self.p_and()
        return v
    def p_and(self):
        v = self.p_lohi()
        while self.peek() == '&':
            self.ti += 1; v = v & self.p_lohi()
        return v
    def p_lohi(self):
        # ACME: unary < and > bind looser than + - << >>
        t = self.peek()
        if t == '<': self.ti += 1; return self.p_lohi() & 0xff
        if t == '>': self.ti += 1; return (self.p_lohi() >> 8) & 0xff
        return self.p_shift()
    def p_shift(self):
        v = self.p_add()
        while self.peek() in ('<<', '>>'):
            op = self.peek(); self.ti += 1
            r = self.p_add()
            v = v << r if op == '<<' else v >> r
        return v
    def p_add(self):
        v = self.p_mul()
        while self.peek() in ('+', '-'):
            op = self.peek(); self.ti += 1
            r = self.p_mul()
            v = v + r if op == '+' else v - r
        return v
    def p_mul(self):
        v = self.p_unary()
        while self.peek() in ('*', '/', '%'):
            op = self.peek(); self.ti += 1
            r = self.p_unary()
            if op == '*': v = v * r
            elif op == '/': v = v // r
            else: v = v % r
        return v
    def p_unary(self):
        t = self.peek()
        if t == '-': self.ti += 1; return -self.p_unary()
        if t == '~': self.ti += 1; return ~self.p_unary()
        if t == '!': self.ti += 1; return 0 if self.p_unary() else 1
        return self.p_atom()
    def p_atom(self):
        if self.ti >= len(self.toks):
            raise AsmError("unexpected end of expression")
        m = self.toks[self.ti]; self.ti += 1
        if m.group(1): return int(m.group(1)[1:], 16)
        if m.group(2): return int(m.group(2)[1:], 2)
        if m.group(3): return int(m.group(3))
        if m.group(4): return ord(m.group(4)[1])
        if m.group(7): return self.pc
        if m.group(5) == '(':
            v = self.p_or()
            if self.peek() != ')': raise AsmError("missing )")
            self.ti += 1
            return v
        if m.group(6): return self.lookup(m.group(6), self.ln)
        raise AsmError("bad token %r" % m.group(0))

    def split_args(self, s):
        out = []; cur = ''; q = False
        for ch in s:
            if ch == '"': q = not q; cur += ch
            elif ch == ',' and not q: out.append(cur); cur = ''
            else: cur += ch
        if cur.strip() or out: out.append(cur)
        return [a.strip() for a in out]

    def ev(self, s, lineno, final):
        try:
            return self.expr(s, lineno)
        except Undef as e:
            if final: raise AsmError("undefined symbol %s" % e)
            return None

    def assemble(self, lines):
        self.lines = lines
        prev = None
        for p in range(12):
            final = (p >= 2 and prev is not None and self.syms == prev) or p == 11
            prev = dict(self.syms)
            out = self.run_pass(final)
            if final:
                return out
        raise AsmError("did not converge")

    def run_pass(self, final):
        self.pc = None
        self.defined_now = set()
        self.zone = '_global'
        self.anon_new = {}
        mem = {}
        self.forced_abs = getattr(self, 'forced_abs', set())
        zone_count = 0
        for lineno, raw in enumerate(self.lines, 1):
            try:
                line = self.strip_comment(raw).rstrip()
                if not line.strip():
                    continue
                # anonymous labels
                m = re.match(r'^([-+]+)(\s+|$)', line)
                if m:
                    key = (m.group(1)[0], len(m.group(1)))
                    self.anon_new.setdefault(key, []).append((lineno, self.pc))
                    line = ' ' + line[m.end():]
                    if not line.strip(): continue
                # constant / pc assignment
                m = re.match(r'^\s*(\*|[A-Za-z_.@][A-Za-z0-9_.@]*)\s*=\s*(.+)$', line)
                if m:
                    name, ex = m.group(1), m.group(2)
                    v = self.ev(ex, lineno, final)
                    if name == '*':
                        if v is None: raise AsmError("pc undefined")
                        self.pc = v
                    else:
                        self.define(name, v, lineno)
                    continue
                # label at col 0
                if not line[0].isspace() and not line.startswith('!'):
                    m = re.match(r'^([A-Za-z_.@][A-Za-z0-9_.@]*):?', line)
                    if not m: raise AsmError("bad label")
                    lab = m.group(1)
                    if lab.lower() in OPS or lab.startswith('!'):
                        pass
                    else:
                        self.define(lab, self.pc, lineno)
                        line = line[m.end():]
                if not line.strip():
                    continue
                stmt = line.strip()
                if stmt.startswith('!'):
                    m = re.match(r'^!(\w+)\s*(.*)$', stmt)
                    d, args = m.group(1).lower(), m.group(2)
                    if d in ('zone', 'zn'):
                        zone_count += 1
                        self.zone = (args.strip() or 'z') + '#%d' % zone_count
                    elif d in ('to', 'cpu', 'sl'):
                        pass
                    elif d in ('byte', 'by', '8', 'word', 'wo', '16'):
                        size = 1 if d in ('byte', 'by', '8') else 2
                        for a in self.split_args(args):
                            v = self.ev(a, lineno, final)
                            if v is None: v = 0
                            if final and size == 1 and not (-128 <= v <= 255):
                                raise AsmError("byte out of range: %s=%d" % (a, v))
                            self.emit(mem, v & 0xff)
                            if size == 2: self.emit(mem, (v >> 8) & 0xff)
                    elif d in ('pet', 'text', 'tx', 'scr', 'raw'):
                        for a in self.split_args(args):
                            if a.startswith('"'):
                                s = a[1:-1]
                                if d == 'pet': bs = pet(s)
                                elif d == 'scr': bs = scr(s)
                                else: bs = [ord(c) for c in s]
                                for b in bs: self.emit(mem, b)
                            else:
                                v = self.ev(a, lineno, final) or 0
                                self.emit(mem, v & 0xff)
                    elif d in ('fill', 'fi'):
                        a = self.split_args(args)
                        n = self.ev(a[0], lineno, True)
                        v = self.ev(a[1], lineno, final) if len(a) > 1 else 0
                        for _ in range(n): self.emit(mem, (v or 0) & 0xff)
                    elif d == 'align':
                        a = self.split_args(args)
                        andv = self.ev(a[0], lineno, True)
                        equ = self.ev(a[1], lineno, True) if len(a) > 1 else 0
                        while (self.pc & andv) != equ: self.emit(mem, 0)
                    elif d == 'error':
                        raise AsmError("!error " + args)
                    elif d == 'if':
                        raise AsmError("!if unsupported")
                    else:
                        raise AsmError("unknown directive !" + d)
                    continue
                self.instr(stmt, lineno, mem, final)
            except AsmError as e:
                raise AsmError("line %d: %s\n    %s" % (lineno, e, raw.rstrip()))
        self.anon = self.anon_new
        return mem

    def define(self, name, v, lineno):
        if name.startswith('.') or name.startswith('@'):
            name = self.zone + name
        if name in self.defined_now:
            raise AsmError("label defined twice: %s" % name)
        self.defined_now.add(name)
        self.syms[name] = v

    def strip_comment(self, s):
        q = False; sq = False
        for i, ch in enumerate(s):
            if ch == '"' and not sq: q = not q
            elif ch == "'" and not q:
                # char literal 'x'
                if i + 2 < len(s) and s[i+2] == "'":
                    pass
            elif ch == ';' and not q:
                if i > 0 and s[i-1] == "'" and i + 1 < len(s) and s[i+1] == "'":
                    continue
                return s[:i]
        return s

    def emit(self, mem, b):
        if self.pc is None: raise AsmError("no * = set")
        mem[self.pc] = b
        self.pc += 1

    def instr(self, stmt, lineno, mem, final):
        parts = stmt.split(None, 1)
        mn = parts[0].lower()
        opnd = parts[1].strip() if len(parts) > 1 else ''
        if mn not in OPS: raise AsmError("unknown mnemonic %s" % mn)
        modes = OPS[mn]
        key = (lineno,)
        if 'rel' in modes:
            v = self.ev(opnd, lineno, final)
            self.emit(mem, modes['rel'])
            if v is None: off = 0
            else:
                off = v - (self.pc + 1)
                if final and not (-128 <= off <= 127):
                    raise AsmError("branch out of range (%d)" % off)
            self.emit(mem, off & 0xff)
            return
        if opnd == '' or opnd.lower() == 'a' and 'acc' in modes:
            if 'imp' in modes: self.emit(mem, modes['imp']); return
            if 'acc' in modes: self.emit(mem, modes['acc']); return
            raise AsmError("operand required")
        if opnd.startswith('#'):
            v = self.ev(opnd[1:], lineno, final)
            if 'imm' not in modes: raise AsmError("no immediate mode")
            if v is None: v = 0
            if final and not (-128 <= v <= 255): raise AsmError("immediate out of range %d" % v)
            self.emit(mem, modes['imm']); self.emit(mem, v & 0xff); return
        m = re.fullmatch(r'\((.*)\)\s*,\s*[yY]', opnd)
        if m:
            v = self.ev(m.group(1), lineno, final) or 0
            if final and v > 255: raise AsmError("(zp),y needs zp")
            self.emit(mem, modes['indy']); self.emit(mem, v & 0xff); return
        m = re.fullmatch(r'\((.*),\s*[xX]\s*\)', opnd)
        if m:
            v = self.ev(m.group(1), lineno, final) or 0
            self.emit(mem, modes['indx']); self.emit(mem, v & 0xff); return
        if mn == 'jmp' and opnd.startswith('(') and opnd.endswith(')'):
            v = self.ev(opnd[1:-1], lineno, final) or 0
            self.emit(mem, modes['ind']); self.emit(mem, v & 0xff); self.emit(mem, (v >> 8) & 0xff); return
        idx = ''
        m = re.fullmatch(r'(.*?),\s*([xXyY])', opnd)
        if m:
            opnd = m.group(1); idx = m.group(2).lower()
        v = self.ev(opnd, lineno, final)
        if v is None:
            self.forced_abs.add(lineno)
        zp_ok = v is not None and 0 <= v <= 255 and lineno not in self.forced_abs
        zmode = {'': 'zp', 'x': 'zpx', 'y': 'zpy'}[idx]
        amode = {'': 'abs', 'x': 'absx', 'y': 'absy'}[idx]
        if zp_ok and zmode in modes:
            self.emit(mem, modes[zmode]); self.emit(mem, v & 0xff); return
        if amode not in modes: raise AsmError("addressing mode not available")
        if v is None: v = 0
        if final and not (0 <= v <= 0xffff): raise AsmError("address out of range")
        self.emit(mem, modes[amode]); self.emit(mem, v & 0xff); self.emit(mem, (v >> 8) & 0xff)


def main():
    src, out = sys.argv[1], sys.argv[2]
    symf = sys.argv[3] if len(sys.argv) > 3 else None
    lines = open(src, encoding='latin-1').read().split('\n')
    a = Assembler()
    try:
        mem = a.assemble(lines)
    except AsmError as e:
        print("error:", e); sys.exit(1)
    lo, hi = min(mem), max(mem)
    data = bytes([lo & 0xff, lo >> 8]) + bytes(mem.get(i, 0) for i in range(lo, hi + 1))
    open(out, 'wb').write(data)
    print("%s: $%04x-$%04x (%d bytes)" % (out, lo, hi, hi - lo + 1))
    if symf:
        with open(symf, 'w') as f:
            for k, v in sorted(a.syms.items(), key=lambda kv: (kv[1] if kv[1] is not None else -1)):
                if '#' in k and not k.startswith('_global'):
                    continue
                k2 = k.replace('_global', '')
                f.write("%s = $%04x\n" % (k2, v & 0xffff))

if __name__ == '__main__':
    main()
