vi64 v1 development kit
=======================
src/*.asm        editor source in seven parts (build.sh joins them into out/vi64.asm);
                 f_reu.asm is the REU driver, assembled at the start of the cache area
tools/acmelite.py  small ACME-compatible 6502 assembler used for the build
tools/c64sim.py    6502 + KERNAL + CBM DOS (SEQ/REL/@:/P/S/R/U/$) + REU simulator;
                   C64.add_drive() puts more drives on the bus
tools/harness.py   drives the editor in the simulator with key strings
tools/mkd64.py     writes a .d64 image;  tools/mkhelp.py  help text -> PETSCII SEQ
tests/test_vi64.py, tests/test_more.py   scripted tests  (python3 tests/test_vi64.py)
tests/test_reu.py  REU tests (detection, read/write cache, write-behind, ':' flush,
                   collisions, full queue via the out/vi64_ring64 test build, power cuts)
tests/test_free.py free disk blocks in the top bar (5-minute jiffy timer, :w, failures)
tests/test_at.py   @ disk commands (prompt, :@ closing the file first, resets, errors)
tests/test_chains.py  the cache file itself: every chain (lines, line index,
                   free list) followed on the simulated disk, growth, trimming,
                   counted index records (split, join, pack), the write-behind
                   without an REU, broken chains, a disk that fills as the
                   index grows
VI64_REU=524288 python3 tests/test_vi64.py   runs any suite with a 512K REU attached
tests/fuzz2.py     randomized sessions:  python3 tests/fuzz2.py 0 40
tests/test_tools.py  SLICE and SPLICE (also with vi64 in the same simulated drive)
src/tools/         SLICE and SPLICE: t_head.asm (definitions) + slice.asm or
                   splice.asm + t_common.asm (shared routines, variables);
                   build.sh joins them into out/slice.asm and out/splice.asm
doc/vi64help.txt   source of the VI64HELP file on the disk
doc/manual_src.txt source of out/vi64-manual.txt, the plain-text manual
                   (tools/mkmanual.py: lines of at most 39 characters,
                   only characters that paste safely into VICE)

./build.sh       -> out/vi64.asm, out/vi64.prg, out/vi64.d64 (with SLICE, SPLICE),
                   out/slice.prg, out/splice.prg
With real ACME instead:  acme out/vi64.asm  (and acme out/slice.asm, acme out/splice.asm)

Writing the source
------------------
The sources are written for a human reader. build.sh refuses to build
unless tools/asmlint.py passes and the comments are lined up
(tools/asmfmt.py --check). The house rules:

- Names say what a thing is: no anonymous +/- labels, no one- or
  two-letter labels, no numbered names (t3, ptr2). Local labels in a
  !zone start with a dot (.next_line).
- No hex values in instructions or data. A value gets a name where it is
  defined (PET_COLON = $3a, CPU_PORT = $01) and is used by that name.
  Binary (%00011111) and decimal are fine where the number itself is the
  meaning (a count, a bit mask), with a comment.
- Every branch, jump and call has a comment saying what it is for. Write
  the outcome ("the end of the line", "no room: give up"), not the machine
  state ("Z set").
- Every loop says why it loops: a comment on the loop's label or on a
  comment line just above it.
- ROM routines are named KERNAL_... (or BASIC_...), and every call of one
  has a comment starting "ROM:".
- The shared work bytes scratch0..scratch7 (SLICE/SPLICE: scratch_a..d,
  scratch_word) are only used through local names that say what they
  hold:  .line_len = scratch5 . A global byte borrowed for another use
  gets a local name too, marked "(shared counter)" or "(shared pointer)".
- Comments start in column 32 (tools/asmfmt.py lines them up; it only
  changes whitespace, so the program assembles to the same bytes).

python3 tools/asmlint.py src/*.asm src/tools/*.asm   check the rules
python3 tools/asmfmt.py src/*.asm src/tools/*.asm    line up the comments

License: GPL-3.0-or-later (COPYING). Every source file starts with the GPL
notice and an SPDX-License-Identifier line; put the same block at the top of
any new file (";" comments in .asm, "#" in Python and shell, after a "#!").

Contributions: you keep the copyright on what you contribute and license it
under GPL-3.0-or-later; there is no copyright assignment. "The vi64 authors"
in the notices means all contributors. Releasing vi64 under a different
license needs the consent of every contributor whose work is in it (later
GNU GPL versions are already allowed by "or any later version").
