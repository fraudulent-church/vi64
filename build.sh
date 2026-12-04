#!/bin/sh
# builds out/vi64.asm (single file), out/vi64.prg, out/vi64help.seq, out/vi64.d64
cd "$(dirname "$0")"
mkdir -p out
cat src/a_core.asm src/b_store.asm src/c_files.asm src/c2_reu.asm src/d_normal.asm src/e_ex.asm src/f_reu.asm > out/vi64.asm
python3 tools/acmelite.py out/vi64.asm out/vi64.prg out/vi64.sym || exit 1
python3 - <<'PY'
syms = dict(l.strip().split(' = ') for l in open('out/vi64.sym'))
v = lambda k: int(syms[k][1:], 16)
creg, tot, rp, ms = v('CREG'), v('TOTSLOTS'), v('REUPAGES'), v('MAXSL')
assert v('bss_end') <= creg
assert v('hibss') == v('IDXEND') and v('hibss_end') <= 0xd000, "buffers past the index area"
assert v('lobss_end') <= v('IDX'), "variables past the free record stack area"
assert tot <= ms, "too many cache slots for the tag arrays"
assert tot >= 23, "record cache below 23 slots without REU: %d" % tot
assert tot - rp >= 8, "record cache below 8 slots with REU"
print("buffers $%04x-$%04x" % (v('hibss'), v('hibss_end') - 1))
print("variables end $%04x; REU block $%04x-$%04x (%d pages); cache %d slots, %d with REU"
      % (v('bss_end'), creg, v('reu_end') - 1, rp, tot, tot - rp))
PY
python3 tools/mkhelp.py doc/vi64help.txt out/vi64help.seq
python3 tools/mkd64.py out/vi64.d64 "vi64 v1" "64" out/vi64.prg:vi64:prg out/vi64help.seq:vi64help:seq
# test build: write-behind queue of 64 entries (exercises a full queue)
sed 's/^RINGN    = 8192/RINGN    = 64/' out/vi64.asm | sed 's/^!to "vi64.prg"/!to "vi64_ring64.prg"/' > out/vi64_ring64.asm
python3 tools/acmelite.py out/vi64_ring64.asm out/vi64_ring64.prg out/vi64_ring64.sym > /dev/null || exit 1
