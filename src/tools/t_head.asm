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
; SLICE / SPLICE: companion tools for vi64 - the names of everything
; outside the program (ROM routines, system variables, character codes,
; drive conventions). This file is assembled first, so every name below
; is known before it is used.
;======================================================================

;---------------------------------------------------------------- ROM routines
; Routines in the KERNAL, the C64's operating system in ROM, called
; through its jump table at the top of memory. Every call in the source
; uses these KERNAL_ names, so a ROM call is always recognisable.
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
; Variables the KERNAL keeps in zero page (its own names in brackets).
IO_STATUS         = $90         ; result of the last disk transfer (ST)
LAST_DEVICE       = $ba         ; drive of the last LOAD (FA)
CURSOR_BLINK_OFF  = $cc         ; 0 = the cursor blinks (BLNSW)
CHAR_UNDER_CURSOR = $ce         ; screen code the cursor hides (GDBLN)
CURSOR_IS_SHOWN   = $cf         ; the cursor is drawn right now (BLNON)
CURSOR_LINE_PTR   = $d1         ; start of the cursor's screen line (PNT)
CURSOR_COLUMN     = $d3         ; column of the cursor (PNTR)

; bits of IO_STATUS
IO_TIMEOUT_WRITE  = %00000001
IO_TIMEOUT_READ   = %00000010
IO_END_OF_FILE    = %01000000
IO_NO_DEVICE      = %10000000
IO_ERRORS         = IO_TIMEOUT_WRITE | IO_TIMEOUT_READ | IO_NO_DEVICE

;---------------------------------------------------------------- our zero page
; Pointers for indirect addressing must be in zero page. These three
; locations are free while BASIC is not running a statement.
string_ptr      = $22           ; a message being printed or a name being built
data_ptr        = $fb           ; position in the data buffer
data_end        = $fd           ; end of the run of data to write

;---------------------------------------------------------------- memory
BASIC_START     = $0801         ; where a BASIC program (and our stub) begins
BASIC_TOKEN_SYS = $9e           ; the SYS keyword in a BASIC line
DATA_BUF        = $2000         ; 32 KB buffer for the file data,
DATA_BUF_END    = $a000         ; up to the BASIC ROM

;---------------------------------------------------------------- characters
PET_RETURN      = 13
PET_DEL         = $14           ; the DEL key / delete one character
PET_LOWER_CASE  = $0e           ; switch the screen to lower/upper case
PET_CLEAR       = $93           ; clear the screen
PET_SPACE       = $20
PET_QUOTE       = $22
PET_HASH        = $23
PET_DOLLAR      = $24
PET_STAR        = $2a
PET_COMMA       = $2c
PET_DOT         = $2e
PET_ZERO        = $30
PET_COLON       = $3a
PET_EQUALS      = $3d
PET_QUESTION    = $3f
PET_AT          = $40
PET_LETTER_A    = $41           ; letters as they appear in lower case mode
PET_LETTER_E    = $45
PET_LETTER_L    = $4c
PET_LETTER_N    = $4e
PET_LETTER_P    = $50
PET_LETTER_Q    = $51
PET_LETTER_R    = $52
PET_LETTER_S    = $53
PET_LETTER_V    = $56
PET_LETTER_Y    = $59
PET_SHIFTED_N   = $ce           ; the same letters typed with SHIFT
PET_SHIFTED_Y   = $d9
PET_TILDE       = $7e           ; shown as the pi sign on the C64
PET_CONTROLS_HI = $80           ; codes $80-$9f are control codes, not
PET_PRINTABLE_HI= $a0           ; characters; printable again from $a0
KEY_RUN_STOP    = 3             ; what GETIN gives for RUN/STOP
KEY_BACK_ARROW  = $5f           ; the back-arrow key: cancel
DIGITS_IN_BASE  = 10

;---------------------------------------------------------------- drives
DRIVE_FIRST     = 8             ; disk drives use device numbers 8 to 30
DRIVE_LAST      = 30
DOS_FIRST_ERROR = 20            ; status numbers below 20 are not errors
DOS_POSITION    = PET_LETTER_P  ; "P": go to a record of a REL file
DOS_SCRATCH     = PET_LETTER_S  ; "S": delete a file
DOS_RENAME      = PET_LETTER_R  ; "R": rename a file
DOS_REPLACE     = PET_AT        ; "@:" before a name: replace the file
DOS_DIRECTORY   = PET_DOLLAR    ; "$": the directory
DOS_WILDCARD    = PET_STAR
DOS_CHANNEL_OFS = 96            ; "P" names the channel as 96 + secondary address
NO_COLON        = $ff           ; "no ':' seen" while parsing a name

LF_SRC  = 2                     ; logical files; each uses its own number
LF_DST  = 3                     ; as the secondary address, except the
LF_REL  = 4                     ; directory, which must use 0
LF_DIR  = 5
LF_CMD  = 15                    ; command channel of the whole file's drive
LF_CMD2 = 14                    ; command channel of the parts' drive, if another
SA_DIRECTORY = 0
SA_COMMAND   = 15

;---------------------------------------------------------------- vi64's cache
; A vi64 cache is a REL file of 45-byte records; record 1 is its header
; (its layout is vi64's HEADER_ fields).
CACHE_HEADER_REC = 1
CACHE_H_CLEAN    = 15           ; header: 1 = vi64 closed the cache cleanly
CACHE_H_MODIFIED = 16           ; header: edits not yet written to the file
CACHE_H_NAME_LEN = 23           ; header: the file name and its length
CACHE_H_NAME     = 24
CACHE_HEADER_KEEP= 40           ; how much of the header we look at
CACHE_HASHED_LEN = 14           ; names this long get a hashed cache name:
CACHE_HASH_KEEP  = 10           ; their first 10 characters, "~", 2 hex digits

;---------------------------------------------------------------- limits
PREFIX_MAX  = 24                ; longest drive/partition/path prefix
PARTS_NAME_MAX = 14             ; longest parts name: the parts add two digits
FILE_NAME_MAX = 16              ; longest file name on a CBM drive
MAX_PARTS = 99
FILE_SLOTS = MAX_PARTS + 1      ; file 0 (the whole file) and parts 1..99
INPUT_MAX   = 24                ; longest input (fits after the prompt)
INPUT_MAX_PARTS  = 29           ; after "parts on: "
STATUS_TEXT_MAX = 39            ; longest drive status we keep
DIR_LINE_MAX = 63               ; longest directory line we keep
NUMBER_DIGITS = 8               ; numbers are printed from 8 digits
SCREEN_WIDTH = 40
COUNT_COLUMN = 18               ; where the line count of a part is printed

; what check_one_cache finds out about a vi64 cache
CACHE_IS_FOREIGN = 0            ; not vi64's cache of that file: left alone
CACHE_IS_CLEAN   = 1            ; all its edits are in the file
CACHE_HAS_EDITS  = 2            ; edits not in the file: do not touch the file
