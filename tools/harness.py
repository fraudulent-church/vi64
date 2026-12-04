import sys, os, re
sys.path.insert(0, os.path.dirname(__file__))
from c64sim import C64, Drive, Idle, Halt, CPUError, A2P

DEFAULT_REU = [int(os.environ.get('VI64_REU', '0')) or None]
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SPECIAL = {'esc': 0x5f, 'ret': 0x0d, 'del': 0x14, 'up': 0x91, 'down': 0x11, 'left': 0x9d,
           'right': 0x1d, 'home': 0x13, 'pound': 0x5c, 'stop': 'STOP', 'inst': 0x94,
           'clr': 0x93, 'arrow': 0x5e, 'sret': 0x8d, 'f1': 0x85}

def parse_keys(s):
    out = []
    i = 0
    while i < len(s):
        if s[i] == '{':
            j = s.index('}', i)
            tok = s[i+1:j]
            i = j + 1
            if tok.startswith('ctl-'):
                out.append(ord(tok[4].upper()) - 0x40)
            elif tok.startswith('$'):
                out.append(int(tok[1:], 16))
            else:
                out.append(SPECIAL[tok])
        else:
            out.append(A2P(s[i])); i += 1
    return out

def load_syms(build='vi64'):
    syms = {}
    for line in open(os.path.join(ROOT, 'out/%s.sym' % build)):
        k, v = line.split(' = ')
        syms[k.strip()] = int(v.strip()[1:], 16)
    return syms

class Ed:
    def __init__(self, drive=None, dev=8, reu=None, build='vi64'):
        self.drive = drive or Drive(dev)
        if reu is None:
            reu = DEFAULT_REU[0]
        self.m = C64(self.drive, reu_size=reu)
        self.m.mem[0xba] = dev
        self.sym = load_syms(build)
        prg = open(os.path.join(ROOT, 'out/%s.prg' % build), 'rb').read()
        self.m.load_prg(prg)
        self.exited = False
        try:
            self.m.sys(2061)
        except Idle:
            pass

    def keys(self, s, limit=200_000_000):
        if self.exited:
            raise RuntimeError("editor already exited")
        self.m.keys.extend(parse_keys(s))
        self.m.mem[0xc6] = min(len(self.m.keys), 10)
        try:
            self.m.resume(limit)
        except Idle:
            pass
        except Halt:
            self.exited = True
        return self

    def open(self, name):
        return self.keys(name + '{ret}')

    def screen(self):
        # hide the blinking cursor: put back the char under it
        m = self.m
        save = None
        cp = m.mem[self.sym['cptr']] | (m.mem[self.sym['cptr'] + 1] << 8)
        if 0x400 <= cp < 0x7e8:
            save = m.mem[cp]
            m.mem[cp] = m.mem[self.sym['curunder']]
        lines = m.screen_lines()
        if save is not None:
            m.mem[cp] = save
        return lines

    def status(self):
        return self.screen()[24]

    def rows(self, n=23):
        """text rows (screen rows 1..n)"""
        return [r.rstrip() for r in self.screen()[1:1 + n]]

    def header(self):
        return self.screen()[0]

    def peek(self, name, size=1):
        a = self.sym[name]
        if size == 1: return self.m.mem[a]
        return self.m.mem[a] | (self.m.mem[a+1] << 8)

    def show(self):
        print('\n'.join('|' + r + '|' for r in self.screen()))


def reu_active(e):
    return bool(e.m.reu is not None and e.peek('reu_on'))

def settle(e, max_rounds=400):
    """the user pauses: let the write-behind drain everything.
    (bursts of ~0.5 s idle each, until nothing is waiting)"""
    if not reu_active(e):
        return
    for _ in range(max_rounds):
        if pending(e) == 0:
            break
        e.m.idle_limit = 12000
        e.keys('')
    e.m.idle_limit = 3000

def pending(e):
    return e.peek('rcount', 2) + e.peek('hdrdirty')

def jiffies(e):
    m = e.m.mem
    return m[0xa0] << 16 | m[0xa1] << 8 | m[0xa2]

def wait(e, secs):
    """the user does nothing for secs seconds of the jiffy clock"""
    t0 = jiffies(e)
    e.m.idle_limit = 500
    while (jiffies(e) - t0) % 5184000 < secs * 60:
        e.keys('')
    e.m.idle_limit = 3000

def key_now(e, s):
    """keys, returning as soon as they are handled (no pause after them)"""
    e.m.idle_limit = 20
    e.keys(s)
    e.m.idle_limit = 3000
