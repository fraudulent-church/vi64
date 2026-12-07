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

"""asmlint - check the house rules for the 6502 sources.

  1. Labels have meaningful names: no anonymous +/- labels, no names of one
     or two characters, no numbered scratch names (t3, n1, ptr2 ...).
  2. No hex values in instructions or data: hex appears only where a named
     constant is defined (NAME = $1234) and in the origin (* = $0801).
  3. Every branch, jump and subroutine call has a comment saying what it is
     for (on the same line).
  4. Every loop says why it loops: the label a backward branch or jump goes
     to has a comment on its line or on the line just above.
  5. Routines in ROM are called by names that say so (KERNAL_...), and
     every name for a ROM address ($A000-$BFFF, $E000-$FFFF) that is
     called says so too; the comment on each such call starts with "ROM:"
     (or at least says ROM), so the reader knows the routine is not ours.

Usage: asmlint.py file.asm ...   (exit status 1 if anything is reported)
"""
import re, sys

BRANCHES = {'bcc', 'bcs', 'beq', 'bne', 'bmi', 'bpl', 'bvc', 'bvs'}
JUMPS = BRANCHES | {'jmp', 'jsr'}
MNEMONICS = BRANCHES | {
    'adc', 'and', 'asl', 'bit', 'brk', 'clc', 'cld', 'cli', 'clv', 'cmp', 'cpx',
    'cpy', 'dec', 'dex', 'dey', 'eor', 'inc', 'inx', 'iny', 'jmp', 'jsr', 'lda',
    'ldx', 'ldy', 'lsr', 'nop', 'ora', 'pha', 'php', 'pla', 'plp', 'rol', 'ror',
    'rti', 'rts', 'sbc', 'sec', 'sed', 'sei', 'sta', 'stx', 'sty', 'tax', 'tay',
    'tsx', 'txa', 'txs', 'tya'}
SCRATCH = re.compile(r'^(t\d|n\d|l\d|ptr\d|scratch\w*)$')
ROM_RANGES = ((0xa000, 0xbfff), (0xe000, 0xffff))
ROM_PREFIXES = ('KERNAL_', 'BASIC_')


def split_line(line):
    """-> (code, comment) with ';' inside quotes kept in the code"""
    quote = None
    for i, ch in enumerate(line):
        if quote:
            if ch == quote:
                quote = None
        elif ch in '"\'':
            # a lone ' is a character literal like 'a' only if it closes
            if ch == "'" and not re.match(r"'.'", line[i:i + 3]):
                continue
            quote = ch
        elif ch == ';':
            return line[:i], line[i + 1:]
    return line, ''


def parse(path):
    """-> list of dicts: n, label, mnemonic, operand, comment, code, raw"""
    out = []
    for n, raw in enumerate(open(path, encoding='latin-1'), 1):
        raw = raw.rstrip('\n')
        code, comment = split_line(raw)
        d = dict(n=n, raw=raw, code=code.rstrip(), comment=comment.strip(),
                 label=None, mnemonic=None, operand='', assign=None)
        c = code.rstrip()
        if c and not c[0].isspace():
            m = re.match(r'^([A-Za-z_.@][A-Za-z0-9_.@]*|[-+]+)(?=\s|:|=|$):?', c)
            if m:
                rest = c[m.end():]
                if re.match(r'^\s*=', rest):
                    d['assign'] = m.group(1)
                    d['operand'] = rest.split('=', 1)[1].strip()
                    out.append(d)
                    continue
                if m.group(1).lower() in MNEMONICS:
                    rest = c
                else:
                    d['label'] = m.group(1)
                c = rest
        m = re.match(r'^\s*([A-Za-z]{3})\b\s*(.*)$', c)
        if m and m.group(1).lower() in MNEMONICS:
            d['mnemonic'] = m.group(1).lower()
            d['operand'] = m.group(2).strip()
        elif c.strip():
            d['operand'] = c.strip()          # a directive such as !byte
        out.append(d)
    return out


def number(text):
    text = text.strip()
    try:
        if text.startswith('$'): return int(text[1:], 16)
        if text.startswith('%'): return int(text[1:], 2)
        return int(text)
    except ValueError:
        return None


def check(paths):
    problems = []
    files = {p: parse(p) for p in paths}
    # values of simple constants, for the ROM rule
    consts = {}
    for p, lines in files.items():
        for d in lines:
            if d['assign'] and not d['assign'].startswith('.'):
                v = number(d['operand'].split()[0]) if d['operand'] else None
                if v is not None:
                    consts[d['assign']] = (v, p, d['n'])

    def report(p, d, msg):
        problems.append('%s:%d: %s\n    %s' % (p, d['n'], msg, d['raw'].strip()))

    for p, lines in files.items():
        # local labels (.name) belong to the !zone they are in
        zone, zones = 0, []
        for d in lines:
            if re.match(r'^\s*!(zone|zn)\b', d['code']):
                zone += 1
            zones.append(zone)

        def key(i, name):
            return (zones[i], name) if name.startswith('.') else (None, name)

        labels_at = {}                     # label -> line indexes
        for i, d in enumerate(lines):
            if d['label']:
                labels_at.setdefault(key(i, d['label']), []).append(i)
        for i, d in enumerate(lines):
            name = d['label'] or d['assign']
            # rule 1: names
            if name:
                if re.match(r'^[-+]+$', name):
                    report(p, d, 'anonymous label: give it a name')
                else:
                    base = name.lstrip('.@')
                    if base != '*' and len(base) < 3:
                        report(p, d, 'label "%s" is too short to say what it is' % name)
                    if SCRATCH.match(base) and not (d['assign'] and not name.startswith('.')):
                        report(p, d, 'numbered scratch name "%s": use a name for what it holds' % name)
            if d['mnemonic'] in JUMPS and re.match(r'^[-+]+$', d['operand']):
                report(p, d, 'branch to an anonymous label')
            # scratch variables are used through local names only
            if d['mnemonic'] and d['mnemonic'] not in JUMPS:
                for w in re.findall(r'[A-Za-z_][A-Za-z0-9_]*', d['operand']):
                    if SCRATCH.match(w):
                        report(p, d, 'scratch variable "%s" used directly: give it a local name' % w)
            # rule 2: hex
            code_part = d['code']
            hexes = re.findall(r'\$[0-9a-fA-F]+', code_part)
            if hexes:
                is_def = d['assign'] is not None and not d['assign'].startswith('.')
                if not is_def:
                    report(p, d, 'hex value %s: use a named constant' % hexes[0])
            # rule 3: comments on branches, jumps and calls
            if d['mnemonic'] in JUMPS and not d['comment']:
                report(p, d, '%s without a comment saying what it is for' % d['mnemonic'])
            # rule 4: loops
            if d['mnemonic'] in BRANCHES | {'jmp'}:
                target = d['operand'].split()[0] if d['operand'] else ''
                k = key(i, target) if target else None
                if k in labels_at:
                    # a loop: the label is at or before the branch
                    defs = [j for j in labels_at[k] if j <= i]
                    if defs:
                        j = defs[-1]
                        head = lines[j]
                        k = j - 1               # the line above, past !zone
                        while k >= 0 and re.match(r'^\s*!(zone|zn)\b', lines[k]['code']):
                            k -= 1
                        above = lines[k] if k >= 0 else None
                        has = head['comment'] or (above and not above['code'].strip() and above['comment'])
                        if not has:
                            report(p, head, 'loop head "%s" (looped to from line %d) needs a comment saying why we loop' % (target, d['n']))
            # rule 5: ROM routines
            if d['mnemonic'] in ('jsr', 'jmp'):
                target = d['operand'].split()[0] if d['operand'] else ''
                if target in consts:
                    v = consts[target][0]
                    in_rom = any(a <= v <= b for a, b in ROM_RANGES)
                    if in_rom and not target.startswith(ROM_PREFIXES):
                        report(p, d, 'ROM routine "%s" must be named KERNAL_... or BASIC_...' % target)
                if target.startswith(ROM_PREFIXES) and 'ROM' not in d['comment']:
                    report(p, d, 'call of the ROM routine "%s": say "ROM:" in its comment' % target)
    # each loop head reported once
    seen, uniq = set(), []
    for x in problems:
        if x not in seen:
            seen.add(x)
            uniq.append(x)
    return uniq


if __name__ == '__main__':
    paths = sys.argv[1:]
    probs = check(paths)
    for x in probs:
        print(x)
    if probs:
        print('%d problem(s)' % len(probs))
        sys.exit(1)
