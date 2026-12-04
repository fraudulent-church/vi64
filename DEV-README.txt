vi64 v1 development kit
=======================
src/*.asm        editor source in seven parts (build.sh joins them into out/vi64.asm);
                 f_reu.asm is the REU driver, assembled at the start of the cache area
tools/acmelite.py  small ACME-compatible 6502 assembler used for the build
tools/c64sim.py    6502 + KERNAL + CBM DOS (SEQ/REL/@:/P/S/R/U/$) + REU simulator
tools/harness.py   drives the editor in the simulator with key strings
tools/mkd64.py     writes a .d64 image;  tools/mkhelp.py  help text -> PETSCII SEQ
tests/test_vi64.py, tests/test_more.py   scripted tests  (python3 tests/test_vi64.py)
tests/test_reu.py  REU tests (detection, read/write cache, write-behind, ':' flush,
                   collisions, full queue via the out/vi64_ring64 test build, power cuts)
tests/test_free.py free disk blocks in the top bar (5-minute jiffy timer, :w, failures)
tests/test_at.py   @ disk commands (prompt, :@ closing the file first, resets, errors)
VI64_REU=524288 python3 tests/test_vi64.py   runs any suite with a 512K REU attached
tests/fuzz2.py     randomized sessions:  python3 tests/fuzz2.py 0 40
doc/vi64help.txt   source of the VI64HELP file on the disk

./build.sh       -> out/vi64.asm, out/vi64.prg, out/vi64.d64
With real ACME instead:  acme out/vi64.asm
