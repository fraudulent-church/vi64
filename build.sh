#!/bin/sh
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

# builds out/vi64.asm (single file), out/vi64.prg, out/vi64help.seq, out/vi64.d64

cd "$(dirname "$0")"
mkdir -p out
# the sources must keep the house rules (see DEV-README.txt)
python3 tools/asmlint.py src/*.asm src/tools/*.asm || { echo "asmlint: fix the sources first"; exit 1; }
python3 tools/asmfmt.py --check src/*.asm src/tools/*.asm || { echo "run tools/asmfmt.py on them"; exit 1; }
cat src/a_core.asm src/b_store.asm src/c_files.asm src/c2_reu.asm src/d_normal.asm src/e_ex.asm src/f_reu.asm > out/vi64.asm
python3 tools/acmelite.py out/vi64.asm out/vi64.prg out/vi64.sym || exit 1
python3 - <<'PY'
syms = dict(l.strip().split(' = ') for l in open('out/vi64.sym'))
v = lambda k: int(syms[k][1:], 16)
creg, tot, rp, ms = v('CACHE_AREA'), v('CACHE_AREA_SLOTS'), v('REU_CODE_PAGES'), v('MAX_SLOTS')
assert v('variables_end') <= creg
assert v('high_buffers') == v('INDEX_END') and v('high_buffers_end') <= 0xd000, "buffers past the index area"
assert v('low_variables_end') <= v('LINE_INDEX'), "variables past the free record stack area"
assert v('CHAIN_LISTS_END') <= v('CPU_NMI_VECTOR'), "the chains' record lists reach the CPU vectors"
assert v('UNDER_IO_END') <= 0xe000, "the tables under the I/O chips reach the KERNAL"
assert tot <= ms, "too many cache slots for the tag arrays"
assert tot >= 22, "line cache below 22 slots without REU (22 + LINE_BUF = 23 rows): %d" % tot
assert tot - rp >= 8, "record cache below 8 slots with REU"
print("buffers $%04x-$%04x" % (v('high_buffers'), v('high_buffers_end') - 1))
print("variables end $%04x; REU block $%04x-$%04x (%d pages); cache %d slots, %d with REU"
      % (v('variables_end'), creg, v('reu_code_end') - 1, rp, tot, tot - rp))
PY
python3 tools/mkhelp.py doc/vi64help.txt out/vi64help.seq
python3 tools/mkmanual.py doc/manual_src.txt out/vi64-manual.txt
# test build: write-behind queue of 64 entries (exercises a full queue)
sed 's/^QUEUE_SIZE = 8192 /QUEUE_SIZE = 64   /' out/vi64.asm | sed 's/^!to "vi64.prg"/!to "vi64_ring64.prg"/' > out/vi64_ring64.asm
python3 tools/acmelite.py out/vi64_ring64.asm out/vi64_ring64.prg out/vi64_ring64.sym > /dev/null || exit 1
# companion tools: SLICE and SPLICE
for t in slice splice; do
  cat src/tools/t_head.asm src/tools/$t.asm src/tools/t_common.asm > out/$t.asm
  python3 tools/acmelite.py out/$t.asm out/$t.prg out/$t.sym > /dev/null || exit 1
  python3 - "$t" <<'PY'
import sys
t = sys.argv[1]
syms = dict(l.strip().split(' = ') for l in open('out/%s.sym' % t))
v = lambda k: int(syms[k][1:], 16)
assert v('vars_end') <= v('DATA_BUF'), "%s: variables run into the buffer" % t
print("%s: code $0801-$%04x, variables end $%04x" % (t, v('common_end') - 1, v('vars_end') - 1))
PY
done
python3 tools/mkd64.py out/vi64.d64 "vi64 v1" "64" out/vi64.prg:vi64:prg out/vi64help.seq:vi64help:seq out/slice.prg:slice:prg out/splice.prg:splice:prg
