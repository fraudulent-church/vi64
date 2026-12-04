# vi64 v1 — a vi-style editor for SEQ files on the C64

vi64 is a 40-column, vi-like screen editor for Commodore 64 SEQ files. It
edits through a REL file, so the file can be far larger than C64 memory.
The REL file also stores the whole edit state. When you quit and later
reopen the file, your unsaved changes, the cursor and the scroll position
come back. The SEQ file is only written when you give `:w`.

## Files

| File | What it is |
|---|---|
| `release/vi64.d64` | Disk image with `VI64` (PRG) and `VI64HELP` (a SEQ quick reference you can open in the editor). |
| `release/vi64.prg` | The program on its own (load address $0801). |
| `src/` | The source in seven parts, ACME syntax. `./build.sh` joins them into `out/vi64.asm`, one file that `acme` can assemble, and builds `out/vi64.prg` and `out/vi64.d64`. |
| `tools/`, `tests/` | The assembler, the C64/CBM-DOS/REU simulator and the test suites used to check the editor; see `DEV-README.txt`. |
| `doc/vi64help.txt` | Source of the `VI64HELP` file on the disk. |

## Starting

Copy `VI64` to the CMD HD, then:

```
LOAD"VI64",12      (your drive number)
RUN
```

vi64 uses the drive it was loaded from and asks for a file name:

* `readme` opens README on the current partition.
* `3:readme` or `//letters/:readme` uses a partition or path prefix. vi64
  keeps the prefix for the cache file and for `:w`.
* `#9 readme` switches to drive 9. `#9` on its own just changes the drive.
* `@` followed by a disk command sends it to the drive, e.g. `@s:oldfile`,
  `@r:new=old`, `@i`, `@v`, `@cp3`, `@cd//letters`. `@` on its own shows
  the drive status. See "Disk commands" below.
* An empty name, or ←, returns to BASIC.

If the SEQ file does not exist, you get an empty buffer, and `:w` creates the file.

The start screen also says whether an REU was found. With an REU, starting
takes a moment longer while its cache is cleared: about half a second for
512 KB, about 3 seconds for 16 MB.

**Use a CMD native partition.** The cache uses one disk block per line,
plus about 100 blocks of bookkeeping. A 1541-emulation partition caps a REL
file at roughly 560 lines; native partitions are effectively unlimited for
this editor.

## The REL cache

For `NAME` the cache is `NAME.vr` in the same place. Names longer than 13
characters use the first 10 characters, then `~`, two hex digits and `.vr`.

* **Opening:** if `NAME.vr` exists and belongs to `NAME`, vi64 loads the
  saved state, including unsaved edits, the cursor and the `[modified]`
  flag. Otherwise it builds the cache from the SEQ file.
* **Missing cache:** if `NAME.vr` has been deleted, vi64 rebuilds it from the
  SEQ file.
* **Foreign file:** a REL file with the cache name that is not a vi64 cache
  is never overwritten. You get an error instead.
* **What is held in RAM:** the line you are editing (until you leave
  insert mode or the command finishes), the line index (the order of the
  lines), the list of reusable records and the header.
* **Flushing without an REU:** every time the editor is back in command
  mode, everything that is only in RAM is written to `NAME.vr`. That is
  after ←, after every command, and so also before a `:` command line opens.
  A reversed `*` shows in the top left corner while this happens. Only what
  changed is written: the edited line, the index records that changed, the
  changed part of the free list, and the header.
* **Flushing with an REU:** see the REU section. Changes go to the REU at
  once and reach the disk while you pause, and in full when you type `:`.
* **`:w`:** writes the whole buffer with `OPEN …,"@:NAME,S,W"` (or `@3:NAME`
  with a prefix), so the existing SEQ file is replaced.
* **Quitting:** quitting never deletes the REL file. `:q!` leaves your
  unsaved edits in the cache, so they are there the next time you open the
  file. `:e!` discards them and rebuilds the cache from the SEQ file.
* **Power loss without an REU:** a power cut in command mode loses
  nothing. A power cut in insert mode loses that insert: the next open shows
  the state from the last time you were in command mode and reports
  `[unclean cache]`. You can carry on, or use `:e!` to go back to the SEQ
  file.
* **Power loss with an REU:** the REU is RAM too, so a power cut loses
  whatever was still waiting for the disk. The top bar shows how much room
  is left in the write cache (`reu n`). When it is back at the full number
  (960 for a 512 KB REU), everything is on disk. A cut while the queue is
  draining leaves a file that opens, marked `[unclean cache]`.
* **Cache size:** the REL file never shrinks. To compact it, `:w` and then
  `:e!`.

## Disk commands

Disk commands run only while no file is open, so a command can never meet
the cache file half-written or open. `i`, `v`, `uj`, `n` or a scratch is
then as safe as from BASIC.

* **At the file prompt:** `@cmd` sends `cmd` on the command channel, exactly
  as typed, and shows the drive status below. `@` alone shows the status.
  The prompt comes back, so you can send several commands. After `@cp3` or
  `@cd//letters`, the next file name is looked up in the new partition or
  directory.
* **While editing:** `:@cmd` first writes everything to the cache and closes
  the file, then sends `cmd` at the file prompt. Your edits stay in the
  cache, as after `:q`. Typing the name again brings back the buffer, the
  cursor and unsaved changes; `:w` is not needed first. `:@` alone closes the
  file and shows the status.
* **When the cache cannot be written:** if the drive reports an error, for
  example "72, disk full", `:@` refuses and the file stays open, because
  closing it would lose what is not yet on the disk.
* **After a reset:** after `@uj` or `@ui` the drive does not answer while it
  resets. vi64 asks again for up to 5 seconds before it shows "device not
  present".
* **Speed:** reopening reads the header, the index and the visible lines,
  about 70 records for a 5,000-line file. With an REU, lines are read from
  the disk again the first time you visit them.

## REU (RAM Expansion Unit)

At start vi64 looks for a Commodore REU (1700, 1764, 1750) or a compatible
REU of up to 16 MB, and measures its size from the banks that answer. The start screen says what it found, e.g.
`reu 512k: 256k read + 256k write`. REUs under 128 KB are not used.

* **Half is a read cache.** Every line that is read from the drive or written
  is kept in the REU, one 256-byte slot per record. Lines you have seen come
  back from the REU instead of the drive. A 512 KB REU holds 1,024 lines, a
  2 MB REU 4,096.
* **Half is a write cache.** Every record write goes into the REU instead of
  the drive, so commands no longer wait for the disk. A queue in the REU
  remembers the order the records changed in.
* **Write-behind:** after 2 seconds without a key press, vi64 writes the
  waiting records to the REL file one at a time, oldest first. Before each
  record it checks the keyboard buffer: a key waiting there, even one typed
  while the drive was busy, stops it at once. It carries on at the next
  2-second pause.
* **Top bar:** `reu n` shows the free slots in the write cache. It starts at
  the full number: 192 for 128 KB, 960 for 512 KB, 4,032 for 2 MB, 8,128
  for 4 MB, and 8,192 for 8 MB and up, where the queue is the limit. It goes down as
  changes reach the cache and back up as the write-behind writes them to
  the disk. It drops when a changed line is stored (when you leave insert
  mode or the line), not with every key. One change can take several slots:
  adding or deleting a line also rewrites the line-order records after it.
  At 0 the cache is full, and each further change waits for a disk write,
  as without an REU.
* **Command mode flushes:** typing `:` writes everything to the disk before
  the command line opens. So do `:w`, quitting (`:q`, `:q!`, `:wq`, `ZZ`,
  `ZQ`) and switching files with `:e`. `:e!` drops what is waiting, because
  the cache is rebuilt from the SEQ file anyway.
* **Order on disk:** the header is marked unclean before the first waiting
  record is written, and clean only after the last. A record that shares
  its write slot with another waiting record is written straight away.
* **The REU is taken over:** anything in it, such as a RAM disk, is
  overwritten.
* **Without an REU** nothing changes: the editor flushes to disk every time
  it is back in command mode, as before.

The REU driver sits directly in front of the record cache, at $4E00. Without
an REU vi64 never calls it, and its 7 pages are used as cache slots, so the
stock machine keeps 24 slots. With an REU the C64 keeps 17 slots and the REU
serves the rest.

### Record layout (record length 254)

| Records | Contents |
|---|---|
| 1 | Header: magic `VI64`, version, layout, line count, next new record, free-list size, clean flag, modified flag, cursor and window, SEQ name |
| 2–92 | Line index: 127 two-byte record numbers per record, in line order |
| 93–100 | Free record list (recycled records) |
| 101 and up | One line per record: byte 0 = flags (bit 0: *no CR follows this line*), byte 1 = length (0–252), then the text |

Because lines are found through the index, inserting or deleting lines never
moves records on disk; only index entries move in RAM. A changed line is
written to a fresh record while the old one is kept for undo. Free records
are reused.

## Keys

← (back arrow) is ESC. The cursor keys move in every mode. ↑ stands in for
`^` and £ for `~`, because the C64 has neither key.

**Moving:** `h j k l` / cursor keys / SPACE / DEL, `w b e W B E`, `0` / HOME,
↑ (first non-blank), `$`, `G gg nG :n :$`, `H M L`, `+ - RETURN`,
`f F t T ; ,`, `/text ?text n N * #`, and CTRL with `F B D U E Y` to scroll.
Counts work everywhere (`5j`, `3w`, `d2w`, `2d3w`).

**Editing:** `i a I A o O R`, `x X D C s S Y`, `d c y` + any motion,
`dd cc yy`, `r` (including `r` RETURN), `£` (toggle case), `J`, `p P`
(by line and by character), `u` / CTRL+R (undo / redo), `.` (repeat; `3.`
repeats with a new count), `ZZ`, `ZQ`, CTRL+G (file info), CTRL+L (redraw).
`3ifoo←` and `2obar←` repeat the inserted text.

**Ex commands:** `:w`, `:w other`, `:wq`, `:x`, `:q`, `:q!`, `:e!`,
`:e name`, `:e! name`, `:N`, `:$`, `:s/old/new/[g]`, `:%s/old/new/[g]`,
`:@cmd` (close the file, then send a disk command).
`:q` and `:e name` refuse with "no write since last change" when the buffer
is modified, like vim. `:e! name` switches anyway, and the current file's
edits stay in its own cache.

**Insert mode:** ← ends insert mode, DEL is backspace (at column 0 it joins
the line to the one above), RETURN splits the line, and the cursor keys
move (up/down start a new undo step).

## PETSCII

Every byte value can be stored. In insert mode, every key except ←, RETURN,
DEL, CTRL+V and the four cursor keys is stored exactly as typed. That covers
colour codes (CTRL/C= 1–8), RVS ON/OFF, CLR/HOME, INST, the F keys, C= and
SHIFT graphics, and SHIFT+RETURN. Control codes show as reversed characters,
as in quote mode. To store anything else:

* `CTRL+V` then a key stores that key as-is: ←, RETURN, DEL, a cursor key.
* `CTRL+V 065` stores byte 65 (decimal).
* `CTRL+V x41` stores byte $41.

C=+SHIFT still switches the character set, so PETSCII graphics can be
viewed in the upper-case/graphics set.

Lines longer than 252 bytes, which are common in PETSCII art files with few
CRs, are split over several records that are joined without a CR. A file
that does not end in CR is written back without one. `:w` reproduces the
original bytes exactly. The status line shows `j` when the cursor line
continues into the next one without a CR.

## Screen

The top row is a reversed bar. On the left it shows the free blocks on the
disk, as in `664 free`, then the file name. On the right it shows `ram nn%`;
with an REU, `reu n` (free slots in the write cache) comes before it. When
the bar is full, the end of the file name is cut.

The free blocks come from the drive's directory, the number on the
"blocks free" line. They are read when a file opens, after each `:w`, and
every 5 minutes by the C64's jiffy clock (`TI`). The 5-minute read waits,
like the REU write-behind, for 2 seconds without a key and an empty keyboard
buffer, so it does not hold up typing. It also reads the right partition, because it uses the same drive or
partition prefix as the file (`$0:` for `0:name`). The read opens `$:` plus
a name no file has (CHR$(1)), so the drive sends only the header line and
the count, without the file list. `? free` means the drive did not answer
the last read; the editor tries again 5 minutes later.

`nn` is the share of the line index in use: lines in the file ÷ 11,557,
rounded up. The index is the part of RAM that grows with the file; the
record cache, yank register and undo list have fixed sizes. At 100% no more
lines can be added.

Rows 1–23 show the text. The bottom row shows a message, or
`-- insert --` / `-- replace --`, and on the right the ruler `line,col`,
with `+` beside it when the buffer has changed since the last `:w`.

Left of the ruler, `11545 left` counts down the lines you can still add
before the line index is full (11,557 lines). It counts screen lines: a file
line longer than 252 bytes takes two or more. A long message hides it until
the next key. Together with the free blocks in the top bar it tells you when
you are running out of room. The lines left run out when the file is too
long. The free blocks run out when the disk or partition is too small for
the cache, which takes one block per line.

## Limits and differences from vim

* 11,557 lines and 252 bytes per screen line (longer file lines are split,
  see above).
* Undo is one level, as in vi: `u` undoes the last change and CTRL+R redoes
  it. A change that touches more than 512 lines cannot be undone.
* The yank register holds 6 KB. `dd` still works when the text does not
  fit, but nothing is kept in the register.
* There is no line wrap: long lines scroll sideways.
* Search and `:s` match literal text, case-sensitively. There are no
  regular expressions.
* There is no visual mode, no named registers, no marks, no macros and no
  `:set`.

## Speed

The CPU work per key is small. Time goes to the serial bus. Opening a file
the first time copies it into the cache, one record write per line. After
that, opening reads only the header, the index (one record per 127 lines)
and the visible lines: about 70 records for a 5,000-line file. Moving onto
lines that are not in the 24-line record cache costs one record read each;
only the bytes up to the end of the line are sent.

The flush on returning to command mode writes 4–6 short records for a change
inside lines (`x`, `cw`, typing). Adding or deleting lines shifts the line
order, so every index record after the change is rewritten too: `dd` on line
1 of a 3,000-line file writes 27 records, near the end of the file 5.
JiffyDOS or a fast-bus setup helps a lot. RUN/STOP interrupts searches and
`:%s`.

With a 512 KB REU, in the simulator on a 3,000-line file: `x`, `dd`, `p` and
`o…←` made no drive writes while you work, and returning to lines seen
before made no drive reads. The writes happen during the next pause. A bulk
change bigger than the write cache, such as `:%s` over 3,000 lines with
960 write slots, still writes the overflow at once. A 2 MB REU (4,032 slots)
queues all of it.

## Known issues

* **A full disk without an REU can lose lines.** When the drive refuses a
  write (disk or partition full, "72, disk full"), the error is shown, but
  the lines whose records could not be written are lost once they leave the
  24-record RAM cache. Keep an eye on the free blocks in the top bar. With
  an REU this does not happen: the changes stay waiting in the REU until the
  drive takes them.
* **Not yet run on real hardware.** See "How it was tested".

## Memory map (BASIC ROM switched out while running)

| Address | Use |
|---|---|
| $0200–$024F | command line (BASIC's input buffer) |
| $02A7–$02FE, $033C–$03F9 | small buffers, saved zero page |
| $0801–$494A | program |
| $494B–$4DF1 | variables |
| $4E00–$54FF | REU driver (7 pages); record cache when there is no REU |
| $5500–$65FF | record cache (17 slots; 24 with $4E00–$54FF) |
| $6600–$68FF | line buffers |
| $6900–$6CFF | undo list |
| $6D00–$74EF | free record stack |
| $74F0–$74FD | small variables (header, free blocks) |
| $7500–$CF49 | line index (91 records of 254 bytes) |
| $CF4A–$CFFB | message, drive-status and header buffers |
| $E000–$F7FF | yank register (RAM under the KERNAL ROM) |

The program file is about 19 KB, because the REU driver is loaded straight to
$4E00. The space between the program and the driver holds the variables, and
is all zeros in the file.

RESTORE is ignored while editing. The machine state, the zero page, the
character set and the key-repeat setting are restored when you leave.

## How it was tested

There was no real C64 or emulator available, so the editor was checked in a
purpose-built simulator: a 6502 core with the `$01` memory banking, the
KERNAL calls the editor uses, a CBM-DOS model with SEQ files, REL files
(P command, record padding, EOI at the last non-zero byte, file extension),
`@:` replace, scratch, rename, drive reset and directory listings (`$` on
secondary address 0), and an REU (REC registers, stash and fetch DMA,
autoload, bank aliasing on small units).

* 82 scripted tests pass. The two main suites also pass unchanged with a
  128 KB, 512 KB and 2 MB REU attached.
* Two tests check the 2-second pause: keys 1.9 s apart never start the
  write-behind, and a key typed during a disk read stops it before the next
  record.
* Ten tests cover disk commands: at the prompt and with `:@`, the cache
  complete and no file open when the command reaches the drive, a partition
  change, a drive reset, a drive that does not come back, and a cache that
  cannot be written.
* Ten tests cover the free-block count: the layout, the 5-minute timer
  (moving the jiffy clock on), waiting for a pause, midnight, `:w`, a drive
  that does not answer, and reads in the middle of insert mode and the `:`
  prompt.
* Over 130 randomized editing sessions pass, with and without an REU,
  including random pauses. They check the record bookkeeping and that
  quit and reopen gives back the identical buffer and cursor.
* The power-cut tests copy the simulated disk at random points (after a
  command, after a pause, in the middle of a write-behind drain) and check
  that a fresh machine opens it and, after a pause, finds exactly the
  buffer that was on screen.

It has **not** been run on real hardware yet. Try it first on a copy of a
file on a scratch partition. If your drive behaves differently, the most
likely places are reading a REL record right after the `P` command, and
creating the REL file. For the REU, the detection writes one byte into
every 64K bank and checks which ones read back. For the free blocks, a
drive that rejects the `$:` + CHR$(1) name, or has no free channel while the
REL file is open (possible on a 1541), shows `? free` and editing carries on
as normal.
