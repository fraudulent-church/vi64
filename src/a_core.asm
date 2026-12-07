; vi64 - a vi-style screen editor for the Commodore 64, with SLICE and SPLICE
; Copyright (C) 2026  The vi64 authors
; SPDX-License-Identifier: GPL-3.0-or-later
;
; This program is free software: you can redistribute it and/or modify
; it under the terms of the GNU General Public License as published by
; the Free Software Foundation, either version 3 of the License, or
; (at your option) any later version.
;
; This program is distributed in the hope that it will be useful,
; but WITHOUT ANY WARRANTY; without even the implied warranty of
; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
; GNU General Public License for more details.
;
; You should have received a copy of the GNU General Public License
; along with this program (the file COPYING).  If not, see
; <https://www.gnu.org/licenses/>.
;
;======================================================================
; vi64 - a vi-style 40-column screen editor for the Commodore 64
;
; SEQ files are edited through a REL file that acts as a persistent
; edit cache ("<name>.vr" next to the SEQ file). Each text line lives
; in one 254-byte record; the line order is an index kept in RAM and
; mirrored in the REL file together with the editor state, so quitting
; and re-opening a file brings back the exact edit state. The SEQ file
; is only written by :w (always as "@:name,s,w").
;
; This first part holds the names of everything (ROM routines, system
; variables, keys, memory layout, our zero page), the start and exit,
; the screen, the status line and header, messages and the keyboard.
;
; Conventions used in all parts:
; - Routines in the KERNAL ROM are called by KERNAL_ names.
; - scratch0 .. scratch7 are shared work bytes; a routine that uses one
;   gives it a local name (.name = scratch3) saying what it holds there.
; - Comments on branches say what the branch is for; "(always taken)"
;   marks a conditional branch that is used as a jump.
;
; Assemble with ACME:   acme vi64.asm      (writes vi64.prg)
;======================================================================
!to "vi64.prg", cbm
!cpu 6502

;---------------------------------------------------------------- ROM routines
; Routines in the KERNAL, the C64's operating system in ROM, called
; through its jump table at the top of memory.
KERNAL_SETLFS  = $ffba          ; set logical file, device, secondary address
KERNAL_SETNAM  = $ffbd          ; set the name for the next OPEN
KERNAL_OPEN    = $ffc0          ; open a logical file
KERNAL_CLOSE   = $ffc3          ; close a logical file
KERNAL_CHKIN   = $ffc6          ; take input from a logical file
KERNAL_CHKOUT  = $ffc9          ; send output to a logical file
KERNAL_CLRCHN  = $ffcc          ; back to keyboard input and screen output
KERNAL_CHRIN   = $ffcf          ; read one byte from the input file
KERNAL_CHROUT  = $ffd2          ; write one byte to the output file (screen)
KERNAL_GETIN   = $ffe4          ; take one key from the keyboard buffer
KERNAL_STOP    = $ffe1          ; is the RUN/STOP key held down?

;---------------------------------------------------------------- system variables
; Locations the KERNAL and the hardware use (their KERNAL names in brackets).
ZERO_PAGE      = $00            ; the start of zero page
CPU_PORT       = $01            ; which ROMs are visible
IO_STATUS      = $90            ; result of the last disk transfer (ST)
KEYS_WAITING   = $c6            ; keys in the keyboard buffer (NDX)
JIFFY_HIGH     = $a0            ; the jiffy clock TI, counting 60 per second,
JIFFY_MIDDLE   = $a1            ; high byte first
JIFFY_LOW      = $a2
LAST_DEVICE    = $ba            ; drive of the last LOAD (FA)
TEXT_COLOR     = $0286          ; the colour the KERNAL prints in (COLOR)
KEY_REPEAT     = $028a          ; which keys repeat when held (RPTFLAG)
NMI_VECTOR     = $0318          ; where the RESTORE key's interrupt goes (NMINV)
VIC_MEMORY_SETUP = $d018        ; where the video chip finds screen and characters
CPU_NMI_VECTOR = $fffa          ; the processor's own vectors, in the RAM under
CPU_IRQ_VECTOR = $fffe          ; the KERNAL while that ROM is switched off

ZP_SAVE_START    = $02          ; zero page $02-$8f is ours while vi64 runs
ZP_SAVE_END      = $90
MEMORY_KERNAL_IO = %00110110    ; CPU_PORT: BASIC ROM off, KERNAL ROM and I/O on
MEMORY_ALL_RAM   = %00110100    ; CPU_PORT: RAM everywhere (no ROM, no I/O)
KEY_REPEAT_ALL   = %10000000    ; KEY_REPEAT: every key repeats

; bits of IO_STATUS
IO_TIMEOUT_WRITE = %00000001    ; the drive did not take a byte in time
IO_TIMEOUT_READ  = %00000010    ; the drive did not send a byte in time
IO_END_OF_FILE   = %01000000    ; the byte just read was the file's last
IO_NO_DEVICE     = %10000000    ; the drive does not answer
IO_ERRORS        = IO_TIMEOUT_WRITE | IO_TIMEOUT_READ | IO_NO_DEVICE

;---------------------------------------------------------------- REU
; The RAM Expansion Unit's controller (the REC 8726 chip) and how we
; ask it to move memory.
REU_REGISTERS   = $df00         ; its registers:
REU_COMMAND     = REU_REGISTERS+1 ; what to do
REU_C64_ADDRESS = REU_REGISTERS+2 ; the C64 address (2 bytes)
REU_EXPANSION_ADDRESS = REU_REGISTERS+4 ; the REU address (3 bytes; the third is the bank)
REU_EXPANSION_BANK = REU_REGISTERS+6
REU_LENGTH      = REU_REGISTERS+7 ; how many bytes (2 bytes)
REU_ADDRESS_CONTROL = REU_REGISTERS+10 ; which address stays fixed
REU_STASH       = %10010000     ; command: copy C64 memory to the REU, now
REU_FETCH       = %10010001     ; command: copy REU memory to the C64, now
REU_STASH_AGAIN = %10110000     ; command: stash now, then reload the registers
                                ; (the next transfer needs only what changes)
REU_FIX_C64_ADDRESS = %10000000 ; address control: the same C64 byte for all (a fill)
REU_TEST_PATTERN  = %01011010   ; written to an address register and read back:
REU_TEST_PATTERN2 = %10100101   ; only an REU keeps them

;---------------------------------------------------------------- screen
SCREEN  = $0400                 ; screen memory
COLOR_RAM = $d800               ; colour memory
SCREEN_WIDTH = 40
SCREEN_ROWS = 25
TEXT_ROWS = 23                  ; text rows on screen (rows 1-23)
SCROLL_LIMIT = 13               ; a cursor this many lines off the screen or more
                                ; is centred, not scrolled to
HEADER_LINE = SCREEN            ; row 0: file name and RAM gauge
STATUS_ROW = 24                 ; status / command row
STATUS_LINE = SCREEN+SCREEN_WIDTH*STATUS_ROW
PAST_END_MARK = $40             ; screen code shown on rows past the end of the file

SCREEN_SPACE    = $20           ; screen codes
SCREEN_STAR     = $2a
SCREEN_PLUS     = $2b
SCREEN_LETTER_J = $0a
SCREEN_REVERSE  = %10000000     ; this bit shows a character reversed
SCREEN_REVERSED_SPACE = SCREEN_SPACE | SCREEN_REVERSE
NO_REDRAW       = $ff           ; redraw_from: no rows to draw
MESSAGE_MAX     = 40            ; the status message fills at most one line
CURSOR_BLINK_BIT = %00010000    ; the cursor blinks with this bit of the jiffy clock

; PETSCII code ranges and how each is shown with screen codes
PET_FIRST_VISIBLE   = $20       ; $00-$1f: control codes, shown reversed
PET_LETTER_RANGE    = $40       ; $40-$5f: screen code = code - $40
PET_GRAPHIC_RANGE   = $60       ; $60-$7f: screen code = code - $20
PET_CONTROL_RANGE_2 = $80       ; $80-$9f: control codes, shown reversed (code + $40)
PET_SHIFTED_RANGE   = $a0       ; $a0-$bf: screen code = code - $40
PET_HIGH_RANGE      = $c0       ; $c0-$fe: screen code = code - $80
PET_PI              = $ff       ; the pi sign,
SCREEN_PI           = $5e       ; shown with this screen code

; PETSCII characters
PET_RETURN      = 13
PET_LOWER_CASE  = $0e           ; switch the screen to lower/upper case
PET_CLEAR       = $93           ; clear the screen
PET_SPACE       = $20
PET_EXCLAMATION = $21
PET_QUOTE       = $22
PET_HASH        = $23
PET_DOLLAR      = $24
PET_PERCENT     = $25
PET_STAR        = $2a
PET_PLUS        = $2b
PET_COMMA       = $2c
PET_MINUS       = $2d
PET_PERIOD      = $2e
PET_SLASH       = $2f
PET_ZERO        = $30
PET_NINE        = $39
PET_COLON       = $3a
PET_SEMICOLON   = $3b
PET_EQUALS      = $3d
PET_QUESTION    = $3f
PET_AT          = $40
PET_LETTER_A    = $41           ; the small letters a-z (as shown in lower case mode)
PET_LETTER_B    = $42
PET_LETTER_L    = $4c
PET_LETTER_Z    = $5a
PET_CAPITAL_A_2 = $61           ; the capitals A-Z, as a second set of codes
PET_CAPITAL_Z_2 = $7a
PET_CAPITAL_A   = $c1           ; the capitals A-Z
PET_CAPITAL_Z   = $da
PET_CAPITAL_BIT = %10000000     ; a small letter with this bit is its capital
PET_TILDE       = $7e           ; "~" in ASCII (a C64 directory shows it as the pi sign)
DIGITS_IN_BASE  = 10

;---------------------------------------------------------------- keys
; What GETIN returns for each key (PETSCII codes).
KEY_STOP  = $03
KEY_RETURN = $0d
KEY_DOWN  = $11
KEY_HOME  = $13
KEY_DEL   = $14
KEY_CTRL_V = $16
KEY_RIGHT = $1d
KEY_ESC   = $5f                 ; the back-arrow key acts as ESC
KEY_UP    = $91
KEY_LEFT  = $9d
KEY_CTRL_B = $02
KEY_CTRL_D = $04
KEY_CTRL_E = $05
KEY_CTRL_F = $06
KEY_CTRL_G = $07
KEY_CTRL_L = $0c
KEY_CTRL_R = $12
KEY_CTRL_U = $15
KEY_CTRL_Y = $19
KEY_POUND = $5c                 ; toggles case (the C64 has no ~ key)
KEY_UP_ARROW = $5e              ; the up-arrow key acts as ^

; letters typed without SHIFT (shown in lower case)
KEY_A = $41
KEY_B = $42
KEY_C = $43
KEY_D = $44
KEY_E = $45
KEY_F = $46
KEY_G = $47
KEY_H = $48
KEY_I = $49
KEY_J = $4a
KEY_K = $4b
KEY_L = $4c
KEY_M = $4d
KEY_N = $4e
KEY_O = $4f
KEY_P = $50
KEY_Q = $51
KEY_R = $52
KEY_S = $53
KEY_T = $54
KEY_U = $55
KEY_V = $56
KEY_W = $57
KEY_X = $58
KEY_Y = $59
KEY_Z = $5a
; letters typed with SHIFT (shown in upper case)
KEY_SHIFT_A = $c1
KEY_SHIFT_B = $c2
KEY_SHIFT_C = $c3
KEY_SHIFT_D = $c4
KEY_SHIFT_E = $c5
KEY_SHIFT_F = $c6
KEY_SHIFT_G = $c7
KEY_SHIFT_H = $c8
KEY_SHIFT_I = $c9
KEY_SHIFT_J = $ca
KEY_SHIFT_L = $cc
KEY_SHIFT_M = $cd
KEY_SHIFT_N = $ce
KEY_SHIFT_O = $cf
KEY_SHIFT_P = $d0
KEY_SHIFT_Q = $d1
KEY_SHIFT_R = $d2
KEY_SHIFT_S = $d3
KEY_SHIFT_T = $d4
KEY_SHIFT_W = $d7
KEY_SHIFT_X = $d8
KEY_SHIFT_Y = $d9
KEY_SHIFT_Z = $da

;---------------------------------------------------------------- layout
; The cache file (a REL file) holds each line as a chain of records of
; RECORD_LEN bytes: up to PIECE_TEXT characters each, linked to the
; previous and the next record of the same line (0: none), like the
; sectors of a disk file. The line index holds each line's first record.
RECORD_LEN   = 45               ; REL record length
PIECE_FLAGS  = 0                ; a record: its flags and text length,
PIECE_PREV   = 1                ; the line's record before it (2 bytes, 0: none),
PIECE_NEXT   = 3                ; the line's record after it (2 bytes, 0: none),
PIECE_DATA   = 5                ; and its text
PIECE_TEXT   = RECORD_LEN-PIECE_DATA ; 40 characters of text per record
PIECE_LENGTH_BITS = %00111111   ; PIECE_FLAGS: how many text bytes the record holds,
PIECE_CONTINUED   = %01000000   ; it is not the line's first record,
PIECE_NO_RETURN   = %10000000   ; (first record) no RETURN follows the line
MAX_PIECES   = 6                ; the most records one line takes
LINE_MAX     = MAX_PIECES*PIECE_TEXT ; 240: the most characters in one line

; In memory a line is a line image: flags, length, text, and the records
; it was read from (its chain).
IMAGE_FLAGS  = 0                ; a line image: its flags,
IMAGE_LEN    = 1                ; its length,
IMAGE_TEXT   = 2                ; its text,
IMAGE_CHAIN  = IMAGE_TEXT+LINE_MAX ; and its records (MAX_PIECES of 2 bytes; 0: none)
IMAGE_SIZE   = IMAGE_CHAIN+2*MAX_PIECES ; 254: it fits in a page
LINE_NO_RETURN = %00000001      ; line flag: no RETURN follows this line in the file
LINE_MULTI   = %10000000        ; index entry, high byte: the line has more than one record
RECORD_NUMBER_BITS = %01111111  ; index entry, high byte: the record number's bits
REC_NUMBER_LIMIT = $80          ; record numbers stay below $8000 (bit 15 is LINE_MULTI)

MAX_SLOTS = 32                  ; most line cache slots (from CACHE_AREA up to LINE_BUF)
IDLE_JIFFIES = 120              ; disk work in the background after 2 s without keys
FREE_BLOCKS_JIFFIES = 5*60*60   ; free blocks are read again every 5 minutes
LINE_BUF  = $7100               ; the line being edited (a line image)
WORK_LINE_BUF = $7200           ; work line buffer (a line image)
TEMP_LINE = WORK_LINE_BUF       ; a line image read once (line_ptr_tmp); never
                                ; needed while WORK_LINE_BUF is in use
LOW_VARIABLES = $7300           ; small variables and buffers, up to LINE_INDEX
; Tables in the RAM under the I/O chips, read and written only between
; hidden_ram_on and hidden_ram_off:
UNDO_LIST = $d000               ; undo record list
UNDO_MAX  = 512                 ; entries

ENTRY_SIZE = 2                  ; bytes per entry of the index, undo list and free stack

; The line index and the free record stack are saved in chains of
; records too, taken as they are needed: each record holds up to
; RECORD_ENTRIES of their entries after the same flags and links as a
; line's record; the flags say how many (PIECE_TABLE + the count). The
; free stack's records are full but for the last. An index record holds
; any number of lines, so that adding or deleting a line rewrites only
; the record that holds it: INDEX_COUNTS keeps each one's count. The
; records of each chain are listed in the RAM under the KERNAL ROM
; (INDEX_CHAIN, FREE_CHAIN), so that any of them can be rewritten; each
; list has a 0 before its first entry and after its last, standing for
; "no record before" and "no record after". A list entry of 0 between
; them is a record not taken yet (sync takes one).
RECORD_ENTRIES = PIECE_TEXT/ENTRY_SIZE ; 20 entries in one record
RECORD_ENTRY_BYTES = ENTRY_SIZE*RECORD_ENTRIES
PIECE_TABLE  = PIECE_CONTINUED|PIECE_NO_RETURN ; PIECE_FLAGS of an index or free
                                ; stack record (no line's record has both bits),
                                ; with the count in PIECE_LENGTH_BITS
COUNT_BITS   = %00111111        ; INDEX_COUNTS: the lines the record holds,
COUNT_DIRTY  = %10000000        ; and "to be written"
PACK_SLACK_SHIFT = 3            ; quitting packs an index more than 1/8 bigger than packed
FREE_STACK = UNDO_LIST+ENTRY_SIZE*UNDO_MAX ; free record stack (under the I/O chips)
FREE_RECS = 36                  ; the most records its chain takes
FREE_MAX  = FREE_RECS*RECORD_ENTRIES ; 720 entries
INDEX_COUNTS = FREE_STACK+ENTRY_SIZE*FREE_MAX ; each index record's count (under
                                ; the I/O chips; INDEX_LIST_MAX bytes)
LINE_INDEX = $7500              ; line index, 2 bytes per line, up to INDEX_TOP
INDEX_TOP = $d000
HIGH_BUFFERS_SIZE = 178+DOT_KEYS_MAX+KEY_QUEUE_MAX ; the buffers kept after the index
                                ; (see high_buffers: 178 bytes, then two key buffers)
INDEX_RECS = (INDEX_TOP-LINE_INDEX-HIGH_BUFFERS_SIZE)/RECORD_ENTRY_BYTES ; the
                                ; most records the index's chain takes
MAX_LINES = INDEX_RECS*RECORD_ENTRIES
INDEX_LIST_MAX = INDEX_RECS+3   ; the most records the index's chain takes: packed
                                ; full it needs INDEX_RECS, and putting lines into
                                ; one record of it can split that into 3 more
UNDER_IO_END = INDEX_COUNTS+INDEX_LIST_MAX ; (the tables under the I/O chips
                                ; must end below $e000)
INDEX_END = LINE_INDEX+INDEX_RECS*RECORD_ENTRY_BYTES ; the end of the last index record
YANK_BUF  = $e000               ; yank register in the RAM under the KERNAL ROM
YANK_BUF_SIZE = $1800           ; up to $f7ff (read with the ROM banked out)
INDEX_CHAIN_LIST = YANK_BUF+YANK_BUF_SIZE ; the chains' record lists, after it:
INDEX_CHAIN = INDEX_CHAIN_LIST+ENTRY_SIZE ; the index's (after its leading 0),
FREE_CHAIN_LIST = INDEX_CHAIN+ENTRY_SIZE*(INDEX_LIST_MAX+1) ; (and its closing 0)
FREE_CHAIN = FREE_CHAIN_LIST+ENTRY_SIZE ; the free stack's (after its leading 0)
CHAIN_LISTS_END = FREE_CHAIN+ENTRY_SIZE*(FREE_RECS+1) ; (and its closing 0;
                                ; they must end below CPU_NMI_VECTOR)
ENTRY_BEFORE = 0                ; chain_entry_ptr: the record before,
ENTRY_THIS   = ENTRY_SIZE       ; the record itself,
ENTRY_AFTER  = 2*ENTRY_SIZE     ; the record after
CHAIN_INDEX  = 0                ; X for chain_lengthen and chain_shorten: the index's
CHAIN_FREE   = ENTRY_SIZE       ; chain, the free stack's (offsets into chain_lengths)

; REL file record map: the header, then records taken as they are
; needed (from high_water up, or given back earlier) for the lines and
; for the chains of the index and the free stack.
REC_HEADER   = 1
REC_POOL_FIRST = 2              ; the first record taken as needed

; header record fields
HEADER_MAGIC  = 0
MAGIC_LEN    = 4                ; "vi64"
HEADER_VERSION    = 4
HEADER_LINE_COUNT = 5
HEADER_HIGH_WATER    = 7
HEADER_FREE_COUNT  = 9
HEADER_INDEX_FIRST = 11         ; the first record of the index's chain
HEADER_FREE_FIRST = 13          ; the first record of the free stack's (0: none)
HEADER_CLEAN  = 15
HEADER_MODIFIED    = 16
HEADER_CURSOR_LINE   = 17
HEADER_CURSOR_COL   = 19
HEADER_TOP_LINE   = 20
HEADER_LEFT_COL   = 22
HEADER_NAME_LEN   = 23
HEADER_NAME   = 24
HEADER_END    = 40
CACHE_VERSION  = 2              ; 2: records of 45 bytes, chained

LF_REL  = 2                     ; logical file = secondary address
LF_SEQ  = 3
LF_CMD  = 15
LF_DIR  = 4                     ; directory, for the free block count
SA_DIRECTORY = 0                ; secondary address 0: the directory as LOAD gets it

; which of the channels are open (files_open)
OPEN_CMD = %00000001            ; the command channel
OPEN_REL = %00000010            ; the REL cache
OPEN_SEQ = %00000100            ; the SEQ file

; file names
PREFIX_MAX    = 20              ; longest drive/path prefix (the part before ':')
FILE_NAME_MAX = 16              ; longest file name the drive allows
NO_COLON      = $ff             ; parse_file_spec: no ':' seen in the spec
CACHE_HASHED_LEN = 14           ; names this long get a shortened cache name,
CACHE_HASH_KEEP  = 10           ; keeping this many of their characters

DRIVE_FIRST = 8                 ; disk drives use device numbers 8 and up,
DRIVE_LAST  = 30                ; up to 30
DOS_POSITION = KEY_P            ; "P": go to a record of a REL file
DOS_SCRATCH  = KEY_S            ; "S": delete a file
DOS_REPLACE  = PET_AT           ; "@" before the name: replace the file
DOS_DIRECTORY = PET_DOLLAR      ; "$": the directory
DOS_FILE_NOT_FOUND = 62         ; status when the file does not exist
NAME_NOBODY_TYPES = 1           ; a file name no one can type: a directory with no files
DOS_CHANNEL_OFS = 96            ; "P" names the channel as 96 + secondary address
DOS_RECORD_NOT_PRESENT = 50     ; status after writing past the end of a REL file
DOS_NO_DRIVE = 99               ; drive_error when the drive does not answer
NEVER_WRITTEN = $ff             ; a REL record never written reads as $ff bytes
FREE_NOT_READ = 0               ; free_state: the free blocks not read yet,
FREE_VALID    = 1               ; free_blocks holds the count,
FREE_FAILED   = 2               ; the last reading failed
NOTHING_MOVED = $ff             ; free_dirty at $ffff: nothing to save
LAST_IN_PAGE = $ff              ; the last byte of a 256-byte page
PET_SHIFTED_SPACE = $a0         ; a blank typed with SHIFT

; what the yank register holds (yank_type)
YANK_EMPTY = 0
YANK_LINES = 1                  ; whole lines
YANK_CHARS = 2                  ; characters within a line

; motion types (flags)
MOTION_LINEWISE  = %00000001    ; acts on whole lines (j, k, G ...)
MOTION_INCLUSIVE = %00000010    ; includes the character it ends on (e, f, $ ...)
MOTION_KEEPS_WANTCOL = %00000100 ; keeps the column the cursor wants (j, k ...)
MOTION_WANTS_EOL = %00001000    ; the cursor wants the end of each line ($)
WANTCOL_END_OF_LINE = $ff       ; want_col: the end of every line ($)

; the kinds of characters word motions tell apart (char_class)
CLASS_BLANK = 0                 ; a space
CLASS_WORD  = 1                 ; a letter or digit (with W, B, E: anything but a space)
CLASS_OTHER = 2                 ; anything else
CLASS_EMPTY_LINE = 3            ; an empty line (a word of its own)

; what f, F, t and T look for (find_type)
FIND_ON          = 0            ; f: onto the character, forward
FIND_ON_BACK     = 1            ; F: onto it, backward
FIND_BEFORE      = 2            ; t: up to just before it, forward
FIND_BEFORE_BACK = 3            ; T: back to just after it
FIND_BACKWARD    = %00000001    ; the bit for backward

; which way a search goes (search_dir)
SEARCH_FORWARD  = 0             ; / and n after it
SEARCH_BACKWARD = 1             ; ? and n after it
SEARCH_REVERSE  = %00000001     ; N: flip this bit

; modes
MODE_NORMAL  = 0
MODE_INSERT  = 1
MODE_REPLACE = 2

CMDLINE_MAX  = 78               ; longest : command line
COUNT_MAX    = 9999             ; the largest count a command takes
SEARCH_MAX   = 40               ; the longest search pattern (and replacement)
EX_WORD_MAX  = 6                ; the longest ex command name (":write" ...)
FIND_ANY_COLUMN = $ff           ; find_backward: a match may start in any column
NUMBER_DIGIT_LIMIT = 6400       ; parse_number: from here, one more digit could pass 65535
DOT_KEYS_MAX = 100              ; keys recorded for '.'
KEY_QUEUE_MAX = 250             ; keys waiting to be replayed
INSERT_MAX  = 120               ; text typed in one insert, kept for '.'

;---------------------------------------------------------------- zero page
; $02-$8f are saved on entry and restored on exit. Pointers must be
; here; so are the most used variables (shorter, faster instructions).
rec_ptr     = $02               ; a line's record image (from line_ptr / get_rec)
table_ptr   = rec_ptr           ;   (the same two bytes: the table dispatch looks in)
entry_ptr   = $04               ; an entry of the line index or the free stack
screen_ptr  = $06               ; a place on the screen
io_ptr      = $08               ; the memory a record is read into / written from
move_src    = $0a               ; memory moves: from,
move_dst    = $0c               ; to,
move_len    = $0e               ; how many bytes
line_no     = $10               ; a line number to work on
number      = line_no           ;   (the same two bytes, holding a number to print)
line_count  = $12               ; how many lines
byte_count  = $14               ; how many bytes
rec_no      = $16               ; a REL record number
cursor_ptr  = $18               ; the cursor's place on the screen
text_ptr    = $1a               ; a message or other text
pos_line_ptr= $1c               ; the record of the line a word motion is on
scratch0    = $1e               ; shared work bytes: each routine names
scratch1    = $1f               ; the ones it uses (.name = scratch3)
scratch2    = $20
scratch3    = $21
scratch4    = $22
scratch5    = $23
scratch6    = $24
scratch7    = $25
print_row   = scratch0          ; print_at's arguments: the row,
print_col   = scratch1          ; and the column
cursor_line     = $26           ; the cursor's line (from 0)
top_line     = $28              ; the line on the top text row
total_lines      = $2a          ; lines in the file
line_buf_line   = $2c           ; the line held in LINE_BUF
motion_line = $2e               ; where a motion ends: line,
typed_count = $30               ; the count typed before a command
high_water  = $32               ; the highest REL record in use
free_count  = $34               ; records on the free stack
undo_line   = $38               ; undo: the change replaced lines from undo_line,
undo_old    = $3a               ; undo_old of them,
undo_new    = $3c               ; by undo_new lines
undo_nlines = $3e               ; undo: lines in the file before the change
undo_curline= $40               ; undo: the cursor's line before the change
times       = $42               ; the count, or 1 without one
range_first = $44               ; a range of lines: first,
range_last  = $46               ; and last
pos_line    = $48               ; a word motion's position: line,
yank_line   = $4a               ; the line being yanked
file_line   = $4c               ; the line being written to / read from the file
swap_count  = $4e               ; undo: how many entries to swap
change_at   = $50               ; a change: its first line,
change_lines= $52               ; and how many lines it replaces
cursor_col      = $54           ; the cursor's column in its line
left_col     = $55              ; the line column on the left screen edge
want_col     = $56              ; the column j and k try to keep
motion_col  = $57               ; where a motion ends: column
mode        = $58               ; MODE_NORMAL, MODE_INSERT or MODE_REPLACE
line_buf_valid  = $59           ; LINE_BUF holds a line
line_buf_dirty  = $5a           ; LINE_BUF was changed
redraw_from = $5b               ; text rows from here down need drawing ($ff: none)
redraw_cursor = $5c             ; the cursor's row needs drawing
undo_valid  = $5d               ; there is a change to undo
undo_undone = $5e               ; the last change was undone (u redoes it)
motion_type = $5f               ; where a motion ends: MOTION_ flags
for_operator= $60               ; the motion is run for an operator (d, c, y)
has_count   = $61               ; a count was typed
write_len   = $62               ; bytes to write into a record
message_len = $63               ; characters in the status message
modified    = $64               ; the text differs from the SEQ file
disk_clean  = $65               ; the cache on disk matches the memory
need_sync   = $66               ; the cache on disk must be brought up to date
did_change  = $67               ; the command just run changed the text
recording   = $68               ; keys are recorded for '.'
undo_curcol = $69               ; undo: the cursor's column before the change
times_byte  = $6b               ; the count, at most 255
char_start  = $6c               ; a range within the current line: start,
char_end    = $6d               ; and end (not included)
pos_col     = $6e               ; a word motion's position: column,
pos_line_len= $6f               ; and the length of its line
pos_crossed = $70               ; the word motion moved onto another line
big_word    = $71               ; W, B, E: words are separated by blanks only
word_class  = $72               ; the class of the character a word motion is on
operator_key= $73               ; the operator being run (d, c, y ...)
command_key = $74               ; the command being run
no_ruler    = $75               ; draw_status leaves out the ruler
; reading and writing a line's chain of records
image_ptr   = $76               ; the line image being read or written
rec_multi   = $78               ; LINE_MULTI if the line of rec_no has more than one record
piece_no    = $79               ; the record of the chain being read or written (from 0)
piece_count = $7a               ; how many records the line takes
piece_len   = $7b               ; how many text bytes this record holds
image_pos   = $7c               ; where this record's text is in the line's text
chain_reuse = $7d               ; write_line_chain may use the chain's records again
taken_pieces= $7f               ; bit n: record n was taken by this write
chain_next  = $80               ; the next record of a chain being followed (2 bytes)
old_entry   = $82               ; line_buf_commit: the line's index entry before (2 bytes)
; saving and loading the chains of the index and the free stack
chain_ptr   = $84               ; an entry of a chain's record list (2 bytes)
entries_ptr = $86               ; the entries of the chain's record being written (2 bytes)
count_ptr   = $88               ; an index record's count in INDEX_COUNTS (2 bytes)

;---------------------------------------------------------------- BASIC stub
BASIC_START = $0801             ; where a BASIC program (and our stub) begins
BASIC_TOKEN_SYS = $9e           ; the SYS keyword in a BASIC line
* = BASIC_START
        ; a one-line BASIC program, "2026 SYS 2061", that starts vi64
        !word basic_line_end, 2026 ; link to the next line; line number
        !byte BASIC_TOKEN_SYS
        !pet "2061"             ; the address of start, in decimal
        !byte 0                 ; the end of the line
basic_line_end
        !word 0                 ; no more lines

;======================================================================
; entry / exit
;======================================================================
; Start vi64 (BASIC's SYS jumps here): save what BASIC needs back, set
; up the machine for editing, and go on to the start-up screen.
!zone start
start   ldx #ZP_SAVE_START
        ; save zero page $02-$8f (BASIC's and the KERNAL's) byte by byte
.save_zero_page
        lda ZERO_PAGE,x
        sta zero_page_save,x
        inx
        cpx #ZP_SAVE_END
        bne .save_zero_page     ; more bytes to save
        cld
        lda #0                  ; clear our zero page work area and variables
        ldx #ZP_SAVE_START
        ; clear zero page $02-$8f byte by byte
.clear_zero_page
        sta ZERO_PAGE,x
        inx
        cpx #ZP_SAVE_END
        bne .clear_zero_page    ; more bytes to clear
        lda #<variables_start   ; clear the variables (only up to bss_end:
        sta move_dst            ; the REU block follows them)
        lda #>variables_start
        sta move_dst+1
        lda #<(variables_end-variables_start)
        sta move_len
        lda #>(variables_end-variables_start)
        sta move_len+1
        jsr mem_zero            ; clear them
        tsx                     ; remember the stack as BASIC left it
        stx basic_stack         ; (nothing pushed since the SYS)
        lda #<ignore_nmi        ; the processor's vectors in the RAM under the
        sta CPU_NMI_VECTOR      ; KERNAL: used while that ROM is switched off
        sta CPU_IRQ_VECTOR      ; to reach the yank register
        lda #>ignore_nmi
        sta CPU_NMI_VECTOR+1
        sta CPU_IRQ_VECTOR+1
        lda CPU_PORT            ; keep the settings we change, to restore
        sta saved_cpu_port      ; them on exit
        lda VIC_MEMORY_SETUP
        sta saved_vic_memory
        lda KEY_REPEAT
        sta saved_key_repeat
        sei                     ; no interrupt while the vector is half changed
        lda NMI_VECTOR
        sta saved_nmi_vector
        lda NMI_VECTOR+1
        sta saved_nmi_vector+1
        lda #<ignore_nmi        ; RESTORE does nothing while editing
        sta NMI_VECTOR
        lda #>ignore_nmi
        sta NMI_VECTOR+1
        cli
        lda #KEY_REPEAT_ALL     ; every key repeats when held
        sta KEY_REPEAT
        lda #MEMORY_KERNAL_IO   ; switch the BASIC ROM off
        sta CPU_PORT
        jsr init_row_table      ; where each screen row starts
        jsr reu_setup           ; find and set up an REU, if there is one
        lda LAST_DEVICE         ; use the drive vi64 was loaded from
        cmp #DRIVE_FIRST
        bcs .drive_found        ; it is a disk drive
        lda #DRIVE_FIRST        ; loaded from tape or so: use drive 8
.drive_found
        sta device
        lda #0
        sta files_open
        sta key_queue_len
        sta key_queue_pos
        sta recording
        sta dot_repeat_len
        sta search_len
        sta yank_type
        sta have_file
        sta message_len
        sta no_ruler
        sta need_sync
        sta pushed_back_key
        sta last_find_char
        jsr screen_init         ; lower case, clear screen, colours
        jmp start_screen        ; on to the start-up screen

; The RESTORE key's interrupt: ignored while editing.
ignore_nmi rti

; Leave to BASIC: close the files, and put back everything start changed.
!zone exit_to_basic
exit_to_basic
        jsr close_all           ; close every file
        lda #PET_CLEAR
        jsr KERNAL_CHROUT       ; ROM: clear the screen
        lda saved_vic_memory
        sta VIC_MEMORY_SETUP
        lda saved_key_repeat
        sta KEY_REPEAT
        sei                     ; no interrupt while the vector is half changed
        lda saved_nmi_vector
        sta NMI_VECTOR
        lda saved_nmi_vector+1
        sta NMI_VECTOR+1
        cli
        lda saved_cpu_port
        sta CPU_PORT
        ldx #ZP_SAVE_START
        ; put back zero page $02-$8f byte by byte
.restore_zero_page
        lda zero_page_save,x
        sta ZERO_PAGE,x
        inx
        cpx #ZP_SAVE_END
        bne .restore_zero_page  ; more bytes to put back
        ldx basic_stack         ; drop whatever is on the stack
        txs
        rts                     ; back to BASIC

;======================================================================
; tables
;======================================================================
; Work out where each screen row starts (row_addr_low/high).
!zone init_row_table
init_row_table
.row_addr = scratch0            ; the start of the row (two bytes)
        lda #<SCREEN
        sta .row_addr
        lda #>SCREEN
        sta .row_addr+1
        ldx #0
        ; one row after another, each SCREEN_WIDTH further on
.next_row
        lda .row_addr
        sta row_addr_low,x
        lda .row_addr+1
        sta row_addr_high,x
        clc
        lda .row_addr
        adc #SCREEN_WIDTH
        sta .row_addr
        bcc .no_carry           ; still within the same 256 bytes
        inc .row_addr+1
.no_carry
        inx
        cpx #SCREEN_ROWS
        bne .next_row           ; more rows to go
        rts

; Turn the PETSCII code in A into the screen code that shows it; control
; codes are shown as reversed characters. (X and Y are kept.)
!zone petscii_to_screen
petscii_to_screen
        cmp #PET_FIRST_VISIBLE
        bcc .control            ; $00-$1f: a control code
        cmp #PET_LETTER_RANGE
        bcc .done               ; $20-$3f: the same code
        cmp #PET_GRAPHIC_RANGE
        bcc .subtract_40        ; $40-$5f
        cmp #PET_CONTROL_RANGE_2
        bcc .subtract_20        ; $60-$7f
        cmp #PET_SHIFTED_RANGE
        bcc .add_40             ; $80-$9f: control codes
        cmp #PET_HIGH_RANGE
        bcc .subtract_40        ; $a0-$bf
        cmp #PET_PI
        bcc .subtract_80        ; $c0-$fe
        lda #SCREEN_PI          ; $ff: the pi sign
.done   rts
.control
        ora #SCREEN_REVERSE     ; shown reversed
        rts
.subtract_40
        sec
        sbc #PET_LETTER_RANGE
        rts
.subtract_20
        sec
        sbc #PET_GRAPHIC_RANGE-PET_LETTER_RANGE
        rts
.add_40 clc                     ; (reversed, like the other control codes)
        adc #PET_LETTER_RANGE
        rts
.subtract_80
        sec
        sbc #PET_CONTROL_RANGE_2
        rts

;======================================================================
; screen
;======================================================================
; Lower/upper case, a clear screen, and the whole colour memory in the
; KERNAL's text colour.
!zone screen_init
screen_init
        lda #PET_LOWER_CASE
        jsr KERNAL_CHROUT       ; ROM: the lower/upper case character set
        lda #PET_CLEAR
        jsr KERNAL_CHROUT       ; ROM: clear the screen
        lda TEXT_COLOR
        ldx #0
        ; colour the screen, a quarter at a time with each value of X
.color_cell
        sta COLOR_RAM,x
        sta COLOR_RAM+256,x
        sta COLOR_RAM+512,x
        sta COLOR_RAM+SCREEN_WIDTH*SCREEN_ROWS-256,x
        inx
        bne .color_cell         ; until all 256 places of each quarter are done
        rts

; Draw text row X (0 to TEXT_ROWS-1): the line it shows, from left_col,
; padded with blanks; rows past the end of the file show the "~" mark.
!zone draw_row
draw_row
.shown_len = scratch2           ; how many characters of the line are shown
        lda row_addr_low+1,x    ; the screen row (text rows start at row 1)
        sta screen_ptr
        lda row_addr_high+1,x
        sta screen_ptr+1
        txa                     ; the line on this row
        clc
        adc top_line
        sta line_no
        lda top_line+1
        adc #0
        sta line_no+1
        lda line_no
        cmp total_lines
        lda line_no+1
        sbc total_lines+1
        bcs .past_end           ; beyond the last line
        jsr line_ptr            ; find the line's record
        ldy #IMAGE_LEN
        lda (rec_ptr),y         ; its length,
        sec
        sbc left_col            ; less what is left of the screen
        bcs .some_shown         ; part of the line is on the screen
        lda #0                  ; all of it is off to the left
.some_shown
        cmp #SCREEN_WIDTH
        bcc .fits               ; it fits on the row
        lda #SCREEN_WIDTH       ; at most a row full
.fits   sta .shown_len
        lda left_col            ; the first character to show
        clc
        adc #IMAGE_TEXT
        adc rec_ptr
        sta entry_ptr
        lda rec_ptr+1
        adc #0
        sta entry_ptr+1
        ldy #0
        ; copy the shown characters to the screen one by one
.next_char
        cpy .shown_len
        beq .pad                ; all shown: fill the rest with blanks
        lda (entry_ptr),y
        jsr petscii_to_screen   ; as a screen code
        sta (screen_ptr),y
        iny
        bne .next_char          ; on to the next character
.past_end
        ldy #0                  ; a row past the end of the file: the mark,
        lda #PAST_END_MARK
        sta (screen_ptr),y
        iny                     ; then blanks
.pad    lda #SCREEN_SPACE
        ; fill the rest of the row with blanks
.pad_cell
        cpy #SCREEN_WIDTH
        beq .done               ; the row is full
        sta (screen_ptr),y
        iny
        bne .pad_cell           ; next place
.done   rts

; Draw the text rows from redraw_from down to the last.
!zone draw_rows
draw_rows
        ldx redraw_from
        ; draw one row after another
.next_row
        cpx #TEXT_ROWS
        bcs .done               ; all rows drawn
        stx draw_row_no
        jsr draw_row            ; draw this one
        ldx draw_row_no
        inx
        bne .next_row           ; on to the next
.done   rts

; Redraw whatever is waiting to be drawn, then the header and the status
; line.
!zone refresh
refresh lda redraw_from
        cmp #NO_REDRAW
        beq .cursor_row         ; no run of rows to draw
        jsr draw_rows           ; draw them
        lda #NO_REDRAW
        sta redraw_from
        lda #0                  ; (the cursor's row was among them)
        sta redraw_cursor
.cursor_row
        lda redraw_cursor
        beq .status             ; the cursor's row is up to date
        sec                     ; the cursor's row on the screen
        lda cursor_line
        sbc top_line
        tax
        jsr draw_row            ; draw it
        lda #0
        sta redraw_cursor
.status jsr draw_header         ; the header
        jmp draw_status         ; and the status line (returning from there)

; Draw the status line: the message, or the mode (insert/replace), and on
; the right the ruler "line,column" with the markers "+" (modified) and
; "j" (the line has no RETURN), and "N left" (lines that can still be
; added) when there is room.
!zone draw_status
draw_status
.ruler_len   = scratch3         ; the ruler's length, once it is built
.ruler_room  = 26               ; a message this wide leaves no room for the ruler
.left_end    = SCREEN_WIDTH-9   ; "N left" ends before the ruler and markers
.left_len    = 5                ; " left"
        ldy #SCREEN_WIDTH-1
        lda #SCREEN_SPACE
        ; clear the status line, from its right end
.clear_cell
        sta STATUS_LINE,y
        dey
        bpl .clear_cell         ; more places to clear
        ldy #0
        lda message_len
        beq .mode               ; no message: show the mode instead
        ; show the message character by character
.message_char
        lda message_buf,y
        jsr petscii_to_screen   ; as a screen code
        sta STATUS_LINE,y
        iny
        cpy message_len
        bne .message_char       ; more characters to show
        cpy #.ruler_room
        bcc .ruler              ; room left for the ruler
        rts                     ; a long message: no ruler
.mode   lda mode
        beq .ruler              ; normal mode: nothing to show
        ldx #<m_insert
        ldy #>m_insert
        cmp #MODE_INSERT
        beq .mode_text          ; "-- insert --"
        ldx #<m_replace         ; "-- replace --"
        ldy #>m_replace
.mode_text
        stx text_ptr
        sty text_ptr+1
        ldy #0
        ; show the mode's name character by character
.mode_char
        lda (text_ptr),y
        beq .ruler              ; the end of the name
        jsr petscii_to_screen   ; as a screen code
        sta STATUS_LINE,y
        iny
        bne .mode_char          ; on to the next character
.ruler  sty status_used         ; how wide the message or mode is
        lda no_ruler
        beq .build_ruler        ; the ruler is wanted
        rts                     ; a progress message: no ruler
.build_ruler
        clc                     ; build "line,col" in ruler_buf: the line
        lda cursor_line         ; counted from 1,
        adc #1
        sta number
        lda cursor_line+1
        adc #0
        sta number+1
        jsr number_to_text      ; as text
        ldx #0
        ; copy its digits one by one
.copy_line
        lda number_text,x
        sta ruler_buf,x
        inx
        cpx number_len
        bne .copy_line          ; more digits to copy
        lda #PET_COMMA          ; a comma,
        sta ruler_buf,x
        inx
        stx .ruler_len
        lda #0                  ; and the column counted from 1
        sta number+1            ; (0 on an empty line)
        lda LINE_BUF+IMAGE_LEN
        beq .column             ; an empty line
        ldy cursor_col
        iny
        tya
.column sta number
        jsr number_to_text      ; as text
        ldx .ruler_len
        ldy #0
        ; copy its digits one by one
.copy_column
        lda number_text,y
        sta ruler_buf,x
        inx
        iny
        cpy number_len
        bne .copy_column        ; more digits to copy
        stx .ruler_len
        lda #SCREEN_WIDTH       ; the ruler ends at the right edge
        sec
        sbc .ruler_len
        tay
        ldx #0
        ; put it on the status line character by character
.show_ruler
        lda ruler_buf,x
        sta STATUS_LINE,y
        iny
        inx
        cpx .ruler_len
        bne .show_ruler         ; more characters to show
        lda #SCREEN_WIDTH-2     ; the markers stand left of the ruler:
        sec
        sbc .ruler_len
        tay
        lda modified
        beq .no_plus            ; not modified: no "+"
        lda #SCREEN_PLUS        ; "+": the text differs from the file
        sta STATUS_LINE,y
.no_plus
        dey
        lda LINE_BUF+IMAGE_FLAGS
        and #LINE_NO_RETURN
        beq .no_j               ; the line has its RETURN: no "j"
        lda #SCREEN_LETTER_J    ; "j": the line has no RETURN in the file
        sta STATUS_LINE,y
.no_j                           ; "N left": lines that can still be added before the line index is
        ; full, ending a blank before the markers, if the message leaves room
        sec
        lda #<MAX_LINES
        sbc total_lines
        sta number
        lda #>MAX_LINES
        sbc total_lines+1
        sta number+1
        jsr number_to_text      ; as text
        lda #.left_end          ; its first column: before the ruler and
        sec                     ; the markers, and wide enough for the
        sbc .ruler_len          ; digits and " left"
        sec
        sbc number_len
        cmp status_used
        beq .done               ; it would touch the message: leave it out
        bcc .done               ; it would cover the message: leave it out
        tay
        ldx #0
        ; show the digits one by one (digits are their own screen codes)
.left_digit
        lda number_text,x
        sta STATUS_LINE,y
        iny
        inx
        cpx number_len
        bne .left_digit         ; more digits to show
        ldx #0
        ; and " left", character by character
.left_char
        lda s_left_screen,x
        sta STATUS_LINE,y
        iny
        inx
        cpx #.left_len
        bne .left_char          ; more characters to show
.done   rts
s_left_screen
        !scr " left"            ; in screen codes

; The top row, reversed. Left: free blocks on the disk ("664 free") and
; the file name. Right: "reu n" (with an REU: free write slots) and
; "ram nn%", nn = the share of the line index in use (lines / MAX_LINES,
; rounded up): the index is the part of the RAM that grows with the file.
!zone draw_header
draw_header
        lda have_file
        bne .have_file          ; a file is open: draw the header
        jmp .done               ; no file: no header (too far for a branch)
.have_file
        jsr calc_ram_percent    ; the "ram nn%" value
        ldy #SCREEN_WIDTH-1
        lda #SCREEN_REVERSED_SPACE
        ; fill the row with reversed blanks, from its right end
.clear_cell
        sta HEADER_LINE,y
        dey
        bpl .clear_cell         ; more places to fill
        lda #0                  ; the right side is built in header_buf
        sta header_len
        lda reu_on
        beq .ram                ; no REU: no "reu n"
        jsr reu_header_via_table ; "reu n  ": free write slots
.ram    ldx #<s_ram
        ldy #>s_ram
        jsr header_add_string   ; "ram "
        lda ram_percent
        sta number
        lda #0
        sta number+1
        jsr header_add_number   ; the percentage
        lda #PET_PERCENT
        jsr header_add_char     ; "%"
        lda #SCREEN_WIDTH-1     ; right aligned, ending in column 38
        sec
        sbc header_len
        tay
        dey                     ; the left side stops one column
        sty header_left_limit   ; before it
        iny
        lda #SCREEN_WIDTH
        jsr header_out          ; show the right side
        lda #0                  ; the left side from column 1: "664 free  "
        sta header_len          ; and the file name
        lda free_state
        beq .name               ; the free blocks have not been read yet
        lsr
        bcc .unknown            ; the last reading failed
        lda free_blocks
        sta number
        lda free_blocks+1
        sta number+1
        jsr header_add_number   ; the number of free blocks
        jmp .free_text          ; and " free"
.unknown
        lda #PET_QUESTION       ; "?": the last reading failed
        jsr header_add_char     ; (header_out ends at the right edge)
.free_text
        ldx #<s_free
        ldy #>s_free
        jsr header_add_string   ; " free  "
.name   ldy #0
        ; add the file name character by character
.name_char
        cpy file_name_len
        beq .show_left          ; all of it added
        lda file_name,y
        jsr header_add_char     ; add the character
        iny
        bne .name_char          ; next character
.show_left
        ldy #1                  ; show it from column 1, up to the right side
        lda header_left_limit
        jmp header_out          ; (returning from there)
.done   rts

; Show the header_len characters of header_buf on the header row, reversed,
; from column Y up to (not including) column A.
!zone header_out
header_out
        sta header_end_col
        ldx #0
        ; show the characters one by one
.next_char
        cpx header_len
        beq .done               ; all shown
        cpy header_end_col
        bcs .done               ; no room for more
        lda header_buf,x
        jsr petscii_to_screen   ; as a screen code
        ora #SCREEN_REVERSE     ; reversed
        sta HEADER_LINE,y
        iny
        inx
        bne .next_char          ; on to the next character
.done   rts

; Add the character in A to header_buf.
header_add_char
        ldx header_len
        sta header_buf,x
        inc header_len
        rts

; Add the 0-terminated text at X/Y to header_buf.
!zone header_add_string
header_add_string
        stx text_ptr
        sty text_ptr+1
        ldy #0
        ; add the characters one by one up to the 0 that ends the text
.next_char
        lda (text_ptr),y
        beq .done               ; the end of the text
        jsr header_add_char     ; add the character
        iny
        bne .next_char          ; on to the next
.done   rts

; Add the number in "number" to header_buf, in decimal.
!zone header_add_number
header_add_number
        jsr number_to_text      ; as text
        ldy #0
        ; add its digits one by one
.next_digit
        lda number_text,y
        jsr header_add_char     ; add the digit
        iny
        cpy number_len
        bne .next_digit         ; more digits to add
        rts

; ram_percent = the share of the line index in use, in percent, rounded
; up: (total_lines * 100 + MAX_LINES - 1) / MAX_LINES. Worked out again only
; when total_lines has changed.
!zone calc_ram_percent
calc_ram_percent
.difference = scratch3          ; percent_acc - MAX_LINES (low two bytes)
.percent    = 100
        lda total_lines
        cmp percent_lines
        bne .changed            ; the line count changed
        lda total_lines+1
        cmp percent_lines+1
        beq .done               ; the same line count: the same percentage
.changed
        lda total_lines
        sta percent_lines
        lda total_lines+1
        sta percent_lines+1
        lda #<(MAX_LINES-1)     ; start from MAX_LINES - 1 (to round up)
        sta percent_acc
        lda #>(MAX_LINES-1)
        sta percent_acc+1
        lda #0
        sta percent_acc+2
        ldx #.percent
        ; add total_lines 100 times
.add_lines
        clc
        lda percent_acc
        adc total_lines
        sta percent_acc
        lda percent_acc+1
        adc total_lines+1
        sta percent_acc+1
        bcc .no_carry           ; no carry into the third byte
        inc percent_acc+2
.no_carry
        dex
        bne .add_lines          ; more times to add
        ; divide by MAX_LINES: count how often it can be taken away
.subtract
        sec
        lda percent_acc
        sbc #<MAX_LINES
        sta .difference
        lda percent_acc+1
        sbc #>MAX_LINES
        sta .difference+1
        lda percent_acc+2
        sbc #0
        bcc .counted            ; it no longer fits: X is the percentage
        sta percent_acc+2
        lda .difference+1
        sta percent_acc+1
        lda .difference
        sta percent_acc
        inx
        bne .subtract           ; (always taken) take it away again
.counted
        stx ram_percent
.done   rts

; Turn "number" (0 to 65535) into decimal text: number_text, number_len.
; The number is used up.
!zone number_to_text
number_to_text
.digit_seen = scratch4          ; a digit other than a leading 0 was stored
.digit      = scratch5          ; the digit being worked out, as a character
.remainder  = scratch6          ; number - the power of ten (low byte)
.powers     = 4                 ; 10000, 1000, 100, 10 (the 1s are left over)
        ldx #0
        ldy #0
        stx .digit_seen
        ; work out one digit for each power of ten, largest first
.next_power
        lda #PET_ZERO
        sta .digit
        ; the digit is how often the power fits: take it away while it does
.subtract
        lda number
        sec
        sbc powers_of_ten_low,x
        sta .remainder
        lda number+1
        sbc powers_of_ten_high,x
        bcc .digit_found        ; it no longer fits: the digit is complete
        sta number+1
        lda .remainder
        sta number
        inc .digit
        bne .subtract           ; (always taken) try the same power again
.digit_found
        lda .digit
        cmp #PET_ZERO
        bne .store              ; not 0: store it
        lda .digit_seen
        beq .skip               ; a leading 0: leave it out
.store  lda .digit
        sta number_text,y
        iny
        sta .digit_seen
.skip   inx
        cpx #.powers
        bne .next_power         ; more powers of ten to go
        lda number              ; what is left is the last digit
        ora #PET_ZERO
        sta number_text,y
        iny
        sty number_len
        rts
powers_of_ten_low
        !byte <10000, <1000, <100, <10
powers_of_ten_high
        !byte >10000, >1000, >100, >10

; Print the 0-terminated PETSCII text at X/Y on the screen, at row
; print_row, column print_col.
!zone print_at
print_at
        stx text_ptr
        sty text_ptr+1
        ldx print_row           ; where the text goes on the screen
        clc
        lda row_addr_low,x
        adc print_col
        sta screen_ptr
        lda row_addr_high,x
        adc #0
        sta screen_ptr+1
        ldy #0
        ; show the text character by character up to the 0 that ends it
.next_char
        lda (text_ptr),y
        beq .done               ; the end of the text
        jsr petscii_to_screen   ; as a screen code
        sta (screen_ptr),y
        iny
        bne .next_char          ; on to the next character
.done   rts

; Point cursor_ptr at the cursor's place on the screen.
!zone cursor_to_text
cursor_to_text
        sec                     ; the cursor's text row
        lda cursor_line
        sbc top_line
        tax
        lda cursor_col          ; and its screen column
        sec
        sbc left_col
        clc
        adc row_addr_low+1,x    ; (text rows start at screen row 1)
        sta cursor_ptr
        lda row_addr_high+1,x
        adc #0
        sta cursor_ptr+1
        rts

;======================================================================
; messages (status line)
;======================================================================
; message_set: make the 0-terminated text at X/Y the status message;
; message_add: add it to the message. Text that does not fit is dropped.
!zone message
message_set
        lda #0
        sta message_len
message_add
        stx text_ptr
        sty text_ptr+1
        ldy #0
        ; add the characters one by one up to the 0 that ends the text
.next_char
        lda (text_ptr),y
        beq .done               ; the end of the text
        ldx message_len
        cpx #MESSAGE_MAX
        bcs .done               ; the message is full
        sta message_buf,x
        inc message_len
        iny
        bne .next_char          ; on to the next character
.done   rts                     ; (message_add_number ends here too)

; Add "number" to the message, in decimal.
message_add_number
        jsr number_to_text      ; as text
        ldy #0
        ; add the digits one by one
.next_digit
        cpy number_len
        beq .done               ; all added (the rts above)
        lda number_text,y
        jsr message_add_char    ; add the digit
        iny
        bne .next_digit         ; on to the next digit

; Add the character in A to the message (dropped if the message is full).
message_add_char
        ldx message_len
        cpx #MESSAGE_MAX
        bcs .full               ; no room
        sta message_buf,x
        inc message_len
.full   rts

; Add the file name, in quotes, to the message.
message_add_file_name
        lda #PET_QUOTE
        jsr message_add_char    ; the opening quote
        ldy #0
        ; add the name character by character
.name_char
        cpy file_name_len
        beq .closing            ; all of it added
        lda file_name,y
        jsr message_add_char    ; add the character
        iny
        bne .name_char          ; next character
.closing
        lda #PET_QUOTE
        jmp message_add_char    ; the closing quote (returning from there)

; Show the text at X/Y as the message right away, without the ruler (for
; progress messages during long work); message_show shows the message
; there is.
!zone message_now
message_now
        jsr message_set         ; make it the message
message_show
        lda #1                  ; no ruler
        sta no_ruler
        jsr draw_status         ; show it
        lda #0
        sta no_ruler
        rts

; Make the drive's last status text the message.
!zone message_drive_status
message_drive_status
        lda #0
        sta message_len
        ldy #0
        ; copy the status text character by character
.next_char
        cpy drive_status_len
        beq .done               ; all copied
        lda drive_status,y
        jsr message_add_char    ; add the character
        iny
        bne .next_char          ; next character
.done   rts

;======================================================================
; keyboard
;======================================================================
; Return the next key in A: a key pushed back by get_literal, else a key
; queued for replay (by '.' or a counted insert), else the keyboard, with
; a blinking cursor at cursor_ptr. While no key comes, background work
; runs once the user has paused for 2 seconds. Keys are recorded for '.'
; while recording is on.
!zone get_key
get_key
.key = scratch7                 ; the key, while the cursor is put away
        lda pushed_back_key
        beq .from_queue         ; nothing pushed back
        ldx #0                  ; take the pushed-back key (once)
        stx pushed_back_key
        jmp .record             ; record it
.from_queue
        ldx key_queue_pos
        cpx key_queue_len
        bcc .queued             ; a key is waiting in the replay queue
        lda #0                  ; the queue is used up: empty it
        sta key_queue_pos
        sta key_queue_len
        sta pausing             ; the pause starts now
        lda JIFFY_LOW
        sta last_key_time
        ldy #0
        lda (cursor_ptr),y      ; what the cursor will cover
        sta char_under_cursor
        ; wait for a key: blink the cursor, and work in the background
        ; once the user pauses
.wait   lda JIFFY_LOW
        and #CURSOR_BLINK_BIT
        beq .cursor_off         ; the cursor's "off" half of the blink
        lda char_under_cursor   ; "on": the character reversed
        eor #SCREEN_REVERSE
        jmp .show               ; show it
.cursor_off
        lda char_under_cursor
.show   ldy #0
        sta (cursor_ptr),y
        jsr KERNAL_GETIN        ; ROM: take a key from the keyboard buffer
        cmp #0
        bne .got_key            ; a key
        lda pausing
        bne .background         ; the user has paused already
        lda JIFFY_LOW           ; how long since the last key?
        sec
        sbc last_key_time
        cmp #IDLE_JIFFIES
        bcc .wait               ; less than 2 seconds: keep waiting
        lda #1                  ; 2 seconds: the user pauses
        sta pausing
.background
        lda KEYS_WAITING        ; never with a key waiting
        bne .wait               ; one came in: take it first
        jsr free_blocks_idle    ; the free blocks, every 5 minutes
        lda KEYS_WAITING        ; (a key may have come during df_idle)
        bne .wait               ; take it first
        lda reu_on
        beq .ram_step           ; no REU
        jsr reu_idle_via_table  ; REU: write one waiting record to the disk
        jmp .wait               ; and keep waiting
.ram_step
        jsr ram_idle_work       ; anything waiting to be written?
        beq .wait               ; no
        ldx #<ram_idle          ; yes: one step of it
        ldy #>ram_idle
        jsr idle_run            ; (done, and the header redrawn)
        jmp .wait               ; and keep waiting
.got_key
        sta .key
        lda char_under_cursor   ; put back what the cursor covered
        ldy #0
        sta (cursor_ptr),y
        lda .key
        jmp .record             ; record the key
.queued lda key_queue,x
        inc key_queue_pos
.record ldx recording
        beq .done               ; not recording for '.'
        ldx dot_keys_len
        cpx #DOT_KEYS_MAX
        bcs .done               ; the recording is full: keep the key out
        sta dot_keys,x
        inc dot_keys_len
.done   rts

; Add the key in A to the replay queue (dropped if the queue is full).
!zone key_queue_add
key_queue_add
        ldx key_queue_pos
        cpx key_queue_len
        bcc .add                ; keys are still waiting: add behind them
        ldx #0                  ; the queue is used up: start it afresh
        stx key_queue_pos
        stx key_queue_len
.add    ldx key_queue_len
        cpx #KEY_QUEUE_MAX
        bcs .done               ; the queue is full
        sta key_queue,x
        inc key_queue_len
.done   rts

; Read a character given literally after CTRL+V: the next key as it is,
; or up to three decimal digits (CTRL+V 065), or "x" and up to two hex
; digits (CTRL+V x41). A key that ends the number early is pushed back
; and read again. Returns the character in A.
!zone get_literal
get_literal
.digit      = scratch3          ; the digit's value
.times_two  = scratch4          ; the value so far, times 2
.max_decimal= 3                 ; at most three decimal digits
.max_hex    = 2                 ; at most two hex digits
        jsr get_key             ; the key after CTRL+V
        cmp #KEY_X
        beq .hex                ; "x": hex digits follow
        jsr is_digit            ; is it a digit?
        bcc .done               ; not a digit: the key itself
        sec
        sbc #PET_ZERO
        sta literal_value       ; the first decimal digit
        lda #1
        sta literal_digits
        ; take further decimal digits: value = value * 10 + digit
.next_decimal
        jsr get_key             ; the next key
        jsr is_digit            ; is it a digit?
        bcc .push_back          ; not a digit: the number has ended
        sec
        sbc #PET_ZERO
        sta .digit
        lda literal_value       ; value * 10 + digit (wraps above 255)
        asl
        sta .times_two
        asl
        asl
        clc
        adc .times_two
        adc .digit
        sta literal_value
        inc literal_digits
        lda literal_digits
        cmp #.max_decimal
        bcc .next_decimal       ; room for another digit
        lda literal_value
        rts
.push_back
        sta pushed_back_key     ; the key that ended the number is read again
        lda literal_value
.done   rts
.hex    lda #0
        sta literal_value
        sta literal_digits
        ; take hex digits: value = value * 16 + digit
.next_hex
        jsr get_key             ; the next key
        jsr hex_value           ; is it a hex digit? (and its value)
        bcs .hex_push_back      ; not a hex digit: the number has ended
        sta .digit
        lda literal_value
        asl
        asl
        asl
        asl
        ora .digit
        sta literal_value
        inc literal_digits
        lda literal_digits
        cmp #.max_hex
        bcc .next_hex           ; room for another digit
        lda literal_value
        rts
.hex_push_back
        sta pushed_back_key     ; the key that ended the number is read again
        lda literal_value
        rts

; Returns with carry set if A is a digit 0 to 9.
!zone is_digit
is_digit
        cmp #PET_ZERO
        bcc .not_digit          ; below "0"
        cmp #PET_NINE+1
        bcs .not_digit          ; above "9"
        sec                     ; report: a digit
        rts
.not_digit    clc               ; report: not a digit
        rts

; Turn the hex digit in A (0-9, a-f) into its value. Returns with carry
; set if A is not a hex digit (A unchanged).
!zone hex_value
hex_value
        cmp #PET_ZERO
        bcc .not_hex            ; below "0"
        cmp #PET_NINE+1
        bcc .decimal            ; 0 to 9
        cmp #KEY_A
        bcc .not_hex            ; between "9" and "a"
        cmp #KEY_F+1
        bcs .not_hex            ; above "f"
        sec                     ; a to f: 10 to 15
        sbc #KEY_A-DIGITS_IN_BASE
        clc                     ; report: a hex digit
        rts
.decimal
        sec                     ; 0 to 9
        sbc #PET_ZERO
        clc                     ; report: a hex digit
        rts
.not_hex sec                    ; report: not a hex digit
        rts
