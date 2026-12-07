# vi64 v1 — a vi-style editor for SEQ files on the C64

vi64 is a 40-column, vi-like screen editor for Commodore 64 SEQ files. It
edits through a REL file, so the file can be far larger than C64 memory.
The REL file also stores the whole edit state. When you quit and later
reopen the file, your unsaved changes, the cursor and the scroll position
come back. The SEQ file is only written when you give `:w`.

## Files

| File | What it is |
|---|---|
| `COPYING` | The GNU General Public License, version 3. |
| `release/vi64.d64` | Disk image with `VI64` (PRG), `VI64HELP` (a SEQ quick reference you can open in the editor), and the companion tools `SLICE` and `SPLICE`. |
| `release/vi64.prg` | The program on its own (load address $0801). |
| `release/slice.prg`, `release/splice.prg` | The companion tools on their own; see "Slice and splice". |
| `src/` | The source in seven parts, ACME syntax. `./build.sh` joins them into `out/vi64.asm`, one file that `acme` can assemble, and builds `out/vi64.prg` and `out/vi64.d64`. `src/tools/` holds the companion tools (`out/slice.asm`, `out/splice.asm` after the build). |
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

**Mind the disk space.** The cache keeps each line in 45-byte records, one
for every 40 characters (at least one per line), and the line index in one
more record per 20 lines. A new cache is 2 blocks and grows with the file.
With the SEQ file and room for `:w` to write its new copy, a 1541 disk holds
a file of about 1,290 lines of 40 characters. For big files use a 1581 or a
CMD native partition. See "How big a file you can edit" below.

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
* **What is held in RAM:** the line you are editing, changed lines waiting
  to be written, the line index (the order of the lines, read whole when the
  file opens), the list of reusable records and the header.
* **Flushing without an REU:** commands never wait for the disk. A changed
  line waits in the line cache, which doubles as the write buffer. After 2
  seconds without a key, vi64 writes what waits to `NAME.vr`: the changed
  lines one by one, then the index records that changed, the changed part
  of the free list, and the header. A key stops it at once; it carries on at
  the next pause. A reversed `*` shows in the top left corner while it
  writes. A waiting line is also written when its cache slot is needed for
  another line.
* **Flushing with an REU:** see the REU section. Changes go to the REU at
  once and reach the disk while you pause.
* **Everything at once:** typing `:` writes everything that waits before the
  command line opens. So do `:w`, quitting (`:q`, `:q!`, `:wq`, `ZZ`, `ZQ`),
  switching files with `:e`, and `:@`. `:e!` drops what is waiting, because
  the cache is rebuilt from the SEQ file anyway.
* **`:w`:** writes the whole buffer with `OPEN …,"@:NAME,S,W"` (or `@3:NAME`
  with a prefix), so the existing SEQ file is replaced.
* **Quitting:** quitting never deletes the REL file. `:q!` leaves your
  unsaved edits in the cache, so they are there the next time you open the
  file. `:e!` discards them and rebuilds the cache from the SEQ file.
* **Power loss without an REU:** a power cut loses what changed since the
  last 2-second pause (or `:`): the next open shows the state of that pause.
  A cut while vi64 is writing in a pause leaves a file that opens, marked
  `[unclean cache]`: the header is marked unclean before the first waiting
  record is written, and clean only after the last. You can carry on, or use
  `:e!` to go back to the SEQ file.
* **Power loss with an REU:** the REU is RAM too, so a power cut loses
  whatever was still waiting for the disk. The top bar shows how much room
  is left in the write cache (`reu n`). When it is back at the full number
  (960 for a 512 KB REU), everything is on disk. A cut while the queue is
  draining leaves a file that opens, marked `[unclean cache]`.
* **Cache size:** nothing is set aside in advance: the line index and the
  list of reusable records take records as they need them, from the same
  pool as the lines. Deleted lines free their records, and new lines reuse
  them before the file grows (up to 720 freed records are kept for reuse).
  The REL file never shrinks on disk. To shrink it, `:w`, then `:@s:name.vr`,
  then open the file again.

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
* **Speed:** reopening reads the header, the whole index (one record per 20
  lines) and the visible lines, about 280 records for a 5,000-line file.
  With an REU, lines are read from the disk again the first time you visit
  them.

## REU (RAM Expansion Unit)

At start vi64 looks for a Commodore REU (1700, 1764, 1750) or a compatible
REU of up to 16 MB, and measures its size from the banks that answer. The start screen says what it found, e.g.
`reu 512k: 256k read + 256k write`. REUs under 128 KB are not used.

* **Half is a read cache.** Every record that is read from the drive or
  written is kept in the REU, one 256-byte slot per record. Lines you have
  seen come back from the REU instead of the drive. A 512 KB REU holds 1,024
  records (a line of up to 40 characters is one record), a 2 MB REU 4,096.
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
  the command line opens, as without an REU (see "Everything at once").
* **Order on disk:** the header is marked unclean before the first waiting
  record is written, and clean only after the last. A record that shares
  its write slot with another waiting record is written straight away.
* **The REU is taken over:** anything in it, such as a RAM disk, is
  overwritten.
* **Without an REU** the line cache is the write buffer: see "Flushing
  without an REU" above.

The REU driver sits directly in front of the line cache, at $5A00. Without
an REU vi64 never calls it, and its 7 pages are used as cache slots, so the
stock machine keeps 23 lines. With an REU the C64 keeps 16 and the REU
serves the rest.

### Record layout (record length 45)

Record 1 is the header. Every other record is taken when it is needed,
from the end of the file or from the list of records given back, and holds
a piece of a chain, like a disk sector:

| Bytes | Contents |
|---|---|
| 0 | flags |
| 1–2 | the record before it in its chain (0: none) |
| 3–4 | the record after it in its chain (0: none) |
| 5–44 | 40 bytes of data |

| Chain | Contents |
|---|---|
| Header (record 1) | magic `VI64`, version, line count, next new record, number of free records, first record of the index chain, first record of the free-list chain, clean flag, modified flag, cursor and window, SEQ name |
| A line | up to 6 records of 40 characters. Flags: bits 0–5 the characters in the record, bit 6 set on every record after the first, bit 7 (first record only) *no CR follows this line* |
| Line index | up to 20 two-byte entries per record, in line order. An entry is the line's first record, with bit 15 set when the line has more than one. Flags: $C0 + the number of entries |
| Free list | the records given back, 20 per record (the last may hold fewer). Flags: $C0 + the number of entries |

No line record has both bits 6 and 7 set, so the flags tell index and free
list records from lines. Their record numbers, and how many lines each
index record holds, are kept in RAM, so any of their records can be
rewritten on its own.

Each index record holds its own share of the lines, so adding or deleting
a line rewrites only the index record that holds it. A record that would
hold more than 20 is split in two (or into records of 20 and two halves for
a big paste); one that empties is given back; two neighbours that fit into
one are joined. Records are therefore mostly 10 to 20 lines full, and a
cache built afresh has them full. Quitting (`:q`, `:q!`, `:wq`, `ZZ`, `ZQ`)
packs the index into full records again when editing has left it with more
than an eighth more records than packed (the status line says "packing the
index..."), so the next open reads about as few index records as a fresh
cache. Packing rewrites only the records from the first one whose lines
change on; a few spare records are left alone, as packing them away could
cost many writes for little gain. Should the list of index records in RAM
fill up while editing, vi64 packs the index then too.

Because lines are found through the index, inserting or deleting lines never
moves records on disk. A changed line is written to fresh records while the
old ones are kept for undo. Free records are reused.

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

Lines longer than 240 bytes, which are common in PETSCII art files with few
CRs, are split into screen lines of up to 240 bytes that are joined without
a CR. A file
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

`nn` is the share of the line index in use: lines in the file ÷ 11,380,
rounded up. The index is the part of RAM that grows with the file; the
record cache, yank register and undo list have fixed sizes. At 100% no more
lines can be added.

Rows 1–23 show the text. The bottom row shows a message, or
`-- insert --` / `-- replace --`, and on the right the ruler `line,col`,
with `+` beside it when the buffer has changed since the last `:w`.

Left of the ruler, `11379 left` counts down the lines you can still add
before the line index is full (11,380 lines). It counts screen lines: a file
line longer than 240 bytes takes two or more. A long message hides it until
the next key. Together with the free blocks in the top bar it tells you when
you are running out of room. The lines left run out when the file is too
long. The free blocks run out when the disk or partition is too small for
the file and its cache.

## How big a file you can edit

On small disks the space runs out first; on a CMD native partition the
11,380-line limit comes first. The cache takes 45 bytes for every 40
characters of a line (at least 45 per line) and 45 more per 20 lines for the
index, so it is about as big as the text for 40- to 80-character lines, and
bigger for short lines.

| Drive or partition | 40-char lines | 80-char lines | 240-char lines |
|---|---|---|---|
| 1541 / D64 / 1541 partition (664 blocks) | 1,294 lines, 52 KB | 659 lines, 52 KB | 222 lines, 52 KB |
| 1571 / D71 / 1571 partition (1,328 blocks) | 2,595 lines, 104 KB | 1,320 lines, 104 KB | 444 lines, 104 KB |
| 1581 / D81 / 1581 partition (3,160 blocks) | 6,188 lines, 248 KB | 3,145 lines, 249 KB | 1,060 lines, 249 KB |
| CMD native partition | 11,380 lines, 456 KB | 11,380 lines, 900 KB | 11,380 lines, 2.7 MB |

The figures are the most that fits on an empty disk or partition holding
only the SEQ file, its cache and room for a second copy of the SEQ file
(`:w` writes the new file before the drive deletes the old one). Leave some
blocks to spare.

* **CMD native partition:** a full 11,380-line file needs about 1.5 MB for
  40-character lines, 2.9 MB for 80-character lines and 8.6 MB for
  240-character lines.
* **1571:** 1571-format drives cap a REL file at 720 data blocks, about
  4,000 records; the caches above stay well under that.
* **Big changes need room:** a change to many lines keeps the old copy of
  each line for undo (up to 512 lines) until the next change. On a nearly
  full disk a big `:%s` can run out of room even though the file fits.
* **An REU** changes the speed, not these figures.

## Slice and splice

Two small programs on the disk cut a big SEQ file into parts and join the
parts back together. Use them to edit a file that is too long for vi64
(11,380 lines) or too big for the disk's cache space, one part at a time.

```
LOAD"SLICE",12
RUN
file to slice: notes
parts on:                (RETURN: next to the file)
lines per part: 300
```

* **SLICE** cuts `NOTES` into `NOTES01`, `NOTES02` … with the number of
  lines you ask for (1–65,535). The last part gets what is left. Each part
  is listed with its line count as it is written, then the totals.
* **SPLICE** asks for `file to make:` and joins `NOTES01`, `NOTES02` … in
  order, up to the first number that is missing, into `NOTES`. If a later
  part exists after a gap, it says which ones it left out.
* **Names** work as in vi64: the drive the program was loaded from,
  `3:notes`, `//dir/:notes`, `#9 notes`, `#9` alone to switch drives. An
  empty line or ← returns to BASIC.
* **Parts on another drive:** the second question, `parts on:`, says where
  the parts are (SLICE writes them there, SPLICE reads them from there).
  The whole file stays where the first answer put it.

  | `parts on:` | Parts |
  |---|---|
  | RETURN | next to the file, same name |
  | `#9` | drive 9, its current partition |
  | `3:` or `//dir/:` | same drive, that partition or path |
  | `#9 3:` | drive 9, partition 3 |
  | `ch`, `#9 ch`, `#9 3:ch` | named `CH01`, `CH02` … instead |

  The file's name can have up to 16 characters; the parts' name up to 14,
  so that the parts fit in 16. A file of 15 or 16 characters therefore
  needs a parts name. Each drive gets its own command channel, so drive
  errors are read from the right drive. SLICE refuses parts that would
  include the file itself (`ch01` cut into parts named `ch`, in the same
  place).
* **Exact copies:** SLICE copies the bytes unchanged and cuts right after
  every Nth RETURN, so `SPLICE` gives back the same file byte for byte, a
  missing RETURN at the end included. The one change SPLICE makes: a part
  other than the last that does not end with RETURN gets one, so its last
  line does not run into the next part's first line.
* **At most 99 parts.** When a file could need more (it has more bytes than
  99 × N), SLICE first reads it once to count the lines. If 99 parts are
  not enough it says so and asks again, with the smallest N that fits.
* **Old parts:** if parts of that name already exist, SLICE lists them and
  asks `go on (y/n)?`. They are replaced (`@:`), and old parts above the
  new last one are deleted, so SPLICE never joins a stale part later.
  Check the list: a file of your own that happens to be called `NOTES07` is
  on it too.
* **Replacing the file:** if `NOTES` exists, SPLICE asks first. It writes to
  `splice.tmp`, next to `NOTES` (so on the file's drive and partition, not
  the parts'), and only at the end scratches the old `NOTES` and renames
  `splice.tmp` to `NOTES`. RUN/STOP, a read error or a full disk deletes
  `splice.tmp` and leaves `NOTES` as it was.
* **vi64 caches:** both programs look for vi64 caches (`NAME.vr`, or the
  hashed name for long names) of the files they will read, replace or
  delete, each next to its file, so on both drives. A cache with unsaved edits, or one that was not closed cleanly,
  stops the program before it writes anything and names the file: open it
  in vi64 and `:w` to keep the edits or `:e!` to drop them. A clean cache of
  a file that is replaced or deleted is scratched too, so vi64 builds a
  fresh one from the new text instead of showing the old one. A REL file
  with a cache name that is not a vi64 cache is left alone.
* **RUN/STOP** is checked every 256 bytes. SLICE then deletes the part it
  was writing and says the parts are incomplete; run it again.
* **Drive channels:** at most the command channel and two SEQ files are
  open on a drive at a time, and a REL file only on its own, so a 1541 is
  fine. With two drives, each has its command channel and one SEQ file.
* **Speed:** the data goes through a 32 KB buffer; time goes to the serial
  bus, about as long as copying the file.
* **Small disks:** a cache stays on the disk after you quit. When you have
  finished with a part, `:w`, then `:@s:notes01.vr` frees its blocks.

## Limits and differences from vim

* 11,380 lines and 240 bytes per screen line (longer file lines are split,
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
the first time copies it into the cache, one record write per 40
characters. After that, opening reads only the header, the whole index (one
record per 20 lines, as quitting packs it) and the visible lines: about 280
records for a 5,000-line file. Moving onto lines that are not in the
23-line cache costs one record read per 40 characters; only the bytes up to
the end of the line are sent.

Without an REU, commands make no disk writes; they wait for the next pause.
Measured in the simulator on a 3,000-line file of 40-character lines:

| Command | Records written in the pause |
|---|---|
| `x`, `cw` | 4 |
| `o` + text + ← | 5–6 |
| `dd` (anywhere in the file) | 3 |
| `dd` four times, then a pause | 4 |

Before the index records held their own counts, `dd` near the top of that
file rewrote about 150 index records. JiffyDOS or a fast-bus setup still
helps a lot. RUN/STOP interrupts searches and `:%s`.

With a 512 KB REU, in the simulator on a 3,000-line file: `x`, `dd`, `p` and
`o…←` made no drive writes while you work, and returning to lines seen
before made no drive reads. The writes happen during the next pause. A bulk
change bigger than the write cache, such as `:%s` over 3,000 lines with
960 write slots, still writes the overflow at once. A 2 MB REU (4,032 slots)
queues all of it.

## Known issues

* **A full disk without an REU can lose lines.** When the drive refuses a
  write (disk or partition full, "72, disk full"), the error is shown and
  the changed lines go on waiting in the line cache; `:` tries again. But a
  waiting line that has to leave the 23-line cache (when you move to lines
  that are not in it) is lost if the drive refuses it then. Keep an eye on
  the free blocks in the top bar. With an REU this does not happen: the
  changes stay waiting in the REU until the drive takes them.
* **Not yet run on real hardware.** See "How it was tested".

## Memory map (BASIC ROM switched out while running)

| Address | Use |
|---|---|
| $0200–$024F | command line (BASIC's input buffer) |
| $02A7–$02FE, $033C–$03F9 | small buffers, saved zero page |
| $0801–$574A | program |
| $574B–$59EE | variables |
| $5A00–$60FF | REU driver (7 pages); line cache when there is no REU |
| $6100–$70FF | line cache and write buffer (16 slots; 23 with $5A00–$60FF) |
| $7100–$72FF | line buffers |
| $7300–$7444 | small variables, record buffers, search patterns |
| $7500–$CDE7 | line index (11,380 lines) |
| $CDE8–$CFF7 | message, drive-status, header and key buffers |
| $D000–$D3FF | undo list (RAM under the I/O chips) |
| $D400–$D99F | free record stack, 720 records (RAM under the I/O chips) |
| $D9A0–$DBDB | how many lines each index record holds (RAM under the I/O chips) |
| $E000–$F7FF | yank register (RAM under the KERNAL ROM) |
| $F800–$FCC7 | record numbers of the index and free-list chains (RAM under the KERNAL ROM) |

The tables under the I/O chips and the KERNAL ROM are read and written with
both switched out and interrupts off, for short stretches (at most a few
milliseconds).

The program file is about 22 KB, because the REU driver is loaded straight to
$5A00. The space between the program and the driver holds the variables, and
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

* 100 scripted tests pass, and 30 more for SLICE and SPLICE (exact parts,
  every byte value, files over 32 KB, the 99-part limit, old parts, gaps,
  replacing, RUN/STOP, a full disk, vi64 caches made by vi64 itself in the
  same simulated drive, long hashed names included, and the parts on a
  second simulated drive, partition or name). The two main suites also pass unchanged with a
  128 KB, 512 KB and 2 MB REU attached.
* Eighteen tests read the cache file itself after editing: every chain's
  links both ways, the flags and counts, no record used twice or both used
  and free, the index and free list chains growing and giving records back,
  index records splitting, joining and being packed when their list in RAM
  is full or on quitting, a broken chain making vi64 build the cache again, a disk that
  fills just as the index needs a record, and that the chains spell out the
  SEQ file. Others check the write-behind without an REU: no disk writes
  while you work, a key stopping the writes in a pause, and changed lines
  written when their cache slot is needed.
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
  command, after a pause, in the middle of a pause's writes, with and
  without an REU) and check that a fresh machine opens it and finds the
  buffer of the last pause, marked unclean when the cut came mid-write.

It has **not** been run on real hardware yet. Try it first on a copy of a
file on a scratch partition. If your drive behaves differently, the most
likely places are reading a REL record right after the `P` command, and
creating the REL file. For the REU, the detection writes one byte into
every 64K bank and checks which ones read back. For the free blocks, a
drive that rejects the `$:` + CHR$(1) name, or has no free channel while the
REL file is open (possible on a 1541), shows `? free` and editing carries on
as normal.

## License

Copyright (C) 2026 The vi64 authors.

vi64, SLICE and SPLICE, and the build and test tools in this repository, are
free software: you can redistribute them and/or modify them under the terms
of the GNU General Public License as published by the Free Software
Foundation, either version 3 of the License, or (at your option) any later
version (SPDX: `GPL-3.0-or-later`). They are distributed in the hope that they
will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty
of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See `COPYING` for the
full text.

### Contributors keep their copyright

There is no copyright assignment and no contributor agreement. Each
contributor keeps the copyright on the code and text they contribute, and
licenses it to everyone under GPL-3.0-or-later, the same terms as the rest of
vi64. "The vi64 authors" in the notices means all of them together.

Because nobody holds all of the copyright, a release of vi64 under any other
license needs the consent of every contributor whose work is in that release
(or their contributions must first be taken out or rewritten). Later
versions of the GNU GPL are already allowed by the "or any later version"
wording and need no new consent.

### Passing it on

When you pass on `vi64.d64` or the PRG files, pass on `COPYING` and this
source with them (or say where the source can be had), as the license asks.
The quick reference on the disk (`VI64HELP`) ends with a two-line license
note.

