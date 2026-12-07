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

"""'@' disk commands with no file open: at the file prompt, and ':@' in
a session, which writes everything to the cache, closes the file and goes
to the file prompt first."""
import sys, os, copy, time
sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'tools'))
sys.path.insert(0, os.path.dirname(__file__))
from test_vi64 import P, NAME, check, eq, FAILS
from test_more import invariants
from harness import Ed, settle, pending, key_now
from c64sim import Drive

K = 1024
REUS = [None, 512 * K]

def prompt(d=None, reu=None):
    d = d or Drive()
    return Ed(d, reu=reu), d

def mk(text='one\rtwo\rthree\r', name='t', reu=None, drive=None):
    d = drive or Drive()
    d.put_seq(NAME(name), P(text))
    e = Ed(d, reu=reu)
    e.open(name)
    return e, d

def cmds(d):
    """commands sent on the command channel, without P positioning"""
    return [l[1] for l in d.log if l[0] == 'cmd' and l[1][:1] != b'P']

def at_prompt(e):
    return e.peek('have_file') == 0 and e.screen()[24].startswith('file:')

def row22(e):
    return e.screen()[22]

def buffer_of(d, name='t'):
    """what a fresh machine finds in the cache on this disk"""
    d2 = copy.deepcopy(d)
    d2.__dict__.pop('command', None)
    e2 = Ed(d2, reu=None)
    e2.open(name)
    e2.keys(':w chk{ret}')
    return d2.files[NAME('chk')].data

def t_prompt_status():
    e, d = prompt()
    e.keys('@{ret}')
    check(at_prompt(e), 'back at the prompt')
    check(row22(e).startswith('00,OK,00,00'), 'status shown: %r' % row22(e))
    eq(cmds(d), [], 'nothing sent')

def t_prompt_command():
    e, d = prompt()
    d.put_seq(b'JUNK', b'x' * 2000)
    d.put_seq(NAME('t'), P('one\r'))
    e.keys('@s:junk{ret}')
    check(b'JUNK' not in d.files, 'scratched')
    eq(cmds(d)[-1], b'S:JUNK', 'sent as typed')
    check(row22(e).startswith('01,FILES SCRATCHED,01,00'), 'status: %r' % row22(e))
    check(at_prompt(e), 'prompt again')
    e.keys('@zap{ret}')
    check(row22(e).startswith('31,SYNTAX ERROR'), 'drive error shown: %r' % row22(e))
    e.keys('  @  i{ret}')
    eq(cmds(d)[-1], b'I', 'blanks before and after @ skipped')
    long = 'm-w' + 'x' * 70
    e.keys('@' + long + '{ret}')
    eq(len(cmds(d)[-1]), len(long), 'long command sent whole')
    e.keys('t{ret}')
    eq(e.peek('have_file'), 1, 'a file name still opens the file')
    eq(e.rows(1)[0], 'one', 'file shown')

def t_prompt_other_drive():
    d = Drive(9)
    d.put_seq(b'JUNK', b'x')
    e = Ed(d, dev=8)
    e.keys('#9{ret}@s:junk{ret}')
    check(b'JUNK' not in d.files, '#9 then @ goes to drive 9')

def t_session_closes_first():
    """':@cmd' in a session: when the command reaches the drive no file is
    open and the cache holds everything; reopening gives it all back"""
    for reu in REUS:
        e, d = mk('\r'.join('line %d' % i for i in range(300)) + '\r', reu=reu)
        d.put_seq(b'JUNK', b'x' * 2000)
        key_now(e, 'dddd')
        key_now(e, 'Ofresh{esc}')
        key_now(e, ':%s/line/LINE/{ret}')
        key_now(e, '40Gx')
        want = P('fresh\r' + ''.join('LINE %d\r' % i for i in range(2, 300)))
        want = want.replace(P('LINE 40\r'), P('INE 40\r'))
        seen = []
        orig = d.command
        def cmd(c):
            if c[:1] == b'S':
                snap = copy.deepcopy(d)
                del snap.command
                seen.append(([ch.kind for ch in d.ch.values()], snap))
            orig(c)
        d.command = cmd
        e.keys(':@s:junk{ret}')
        d.command = orig
        eq(len(seen), 1, 'command sent')
        eq(seen[0][0], [], 'no file open at the drive during the command')
        eq(buffer_of(seen[0][1]), want, 'cache on disk complete (reu %s)' % reu)
        check(at_prompt(e), 'session closed, file prompt')
        check(row22(e).startswith('01,FILES SCRATCHED'), 'status: %r' % row22(e))
        eq(e.m.lfs.get(2), None, 'REL file closed')
        e.keys('t{ret}')
        eq(e.peek('cursor_line', 2), 39, 'cursor back')
        check('+' in e.status(), 'still marked modified: %r' % e.status())
        e.keys(':w{ret}')
        eq(d.files[NAME('t')].data, want, ':w after reopening (reu %s)' % reu)
        invariants(e, 'reopen')

def t_session_status_only():
    e, d = mk()
    n = len(cmds(d))
    e.keys('x:@{ret}')
    check(at_prompt(e), 'closed')
    check(row22(e).startswith('00,OK'), 'status: %r' % row22(e))
    eq(cmds(d)[n:], [], 'nothing sent')
    e.keys('t{ret}')
    eq(e.rows(1)[0], 'ne', 'edit kept')

def t_partition_change():
    """like CP: the next file name is looked up in the other partition"""
    e, d = mk()
    e.keys('x')
    home = d.files
    other = {NAME('x'): copy.deepcopy(home[NAME('t')])}
    orig = d.command
    def cmd(c):
        if c == b'CP5':
            d.files = other
            d.set_err(2, b'partition selected', 5, 0)
            return
        orig(c)
    d.command = cmd
    e.keys(':@cp5{ret}')
    d.command = orig
    check(row22(e).startswith('02,PARTITION SELECTED,05,00'), 'status: %r' % row22(e))
    e.keys('x{ret}')
    eq(e.rows(3), ['one', 'two', 'three'], 'file from partition 5')
    e.keys(':@{ret}')
    d.files = home
    e.keys('t{ret}')
    eq(e.rows(1)[0], 'ne', 'unsaved edit still in partition 1')

def t_drive_reset():
    for where in ('prompt', 'session'):
        e, d = mk()
        if where == 'prompt':
            e.keys(':@{ret}')
        d.reset_attempts = 4                   # silent for 4 bus requests
        e.keys(('@uj' if where == 'prompt' else ':@uj') + '{ret}')
        check(row22(e).startswith('73,'), '%s: status after the reset: %r' % (where, row22(e)))
        e.keys('t{ret}x')
        eq(e.rows(1)[0], 'ne', '%s: file opens after the reset' % where)

def t_drive_gone():
    e, d = prompt()
    d.reset_attempts = 1000                    # never answers again
    e.keys('@uj{ret}')
    check(at_prompt(e), 'prompt still there')
    check(row22(e).startswith('device not present'), 'shown: %r' % row22(e))

def t_cache_unwritable():
    """the cache cannot be written: ':@' is refused, the file stays open"""
    e, d = mk()
    e.keys('x')
    n = len(cmds(d))
    d.wp = True
    e.keys(':')                 # ':' writes what waits first: refused, the error shows
    check(e.status().startswith('26,WRITE PROTECT ON'), 'error shown: %r' % e.status())
    e.keys(':@i{ret}')          # a second ':' opens anyway; ':@' is refused
    eq(e.peek('have_file'), 1, 'still editing')
    check(e.status().startswith('26,WRITE PROTECT ON'), 'error shown: %r' % e.status())
    eq(cmds(d)[n:], [], 'command not sent')
    d.wp = False
    e.keys(':@i{ret}')
    check(at_prompt(e), 'works once the drive takes writes')
    eq(cmds(d)[-1], b'I', 'sent')
    e.keys('t{ret}')
    eq(e.rows(3), ['ne', 'two', 'three'], 'buffer back')

def t_stack():
    e, d = mk('a\r')
    sps = []
    for i in range(30):
        e.keys(':@{ret}t{ret}')
        sps.append(e.m.sp)
    eq(len(set(sps)), 1, 'stack does not grow: %s' % sorted(set(sps)))
    e.keys(':q{ret}')
    check(e.exited, 'returns to BASIC')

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
