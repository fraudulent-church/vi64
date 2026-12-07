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
; The REU in the main program: what the main program needs to decide
; whether there is an REU, and to send record reads and writes through
; it. Everything else for the REU lives in the REU block at CACHE_AREA
; (src/f_reu.asm), called only when reu_on is set, through its jump
; table (the _via_table names); without an REU those pages are record
; cache.
;======================================================================
; Called once at the start: is there an REU, and is the REU code still
; in place? Sets the record cache's place and size to match.
!zone reu_setup
reu_setup
        lda #>CACHE_AREA        ; without an REU, the whole area is cache
        sta cache_base
        lda #CACHE_AREA_SLOTS
        sta cache_slots
        lda #0
        sta reu_on
        sta reu_needs_reload
        ldx #REU_MAGIC_LEN-1
        ; is the REU code still in place (not used as cache by an earlier
        ; run without an REU)? compare its first bytes with "reu1"
.check_magic
        lda reu_code_magic,x
        cmp reu_magic_copy,x
        bne .code_gone          ; no
        dex
        bpl .check_magic        ; compare the next byte
        jsr reu_detect_via_table ; is there an REU, and how big?
        lda reu_half_banks
        beq .done               ; none (or too small): no REU
        lda #1
        sta reu_on
        lda #>(CACHE_AREA+REU_CODE_PAGES*256) ; with an REU, the cache comes
        sta cache_base          ; after the REU code
        lda #CACHE_AREA_SLOTS-REU_CODE_PAGES
        sta cache_slots
        jmp reu_init_via_table  ; set the REU up (returning from there)
.code_gone
        ; The REU code was used as cache (vi64 ran without an REU): we
        ; can only say "load vi64 again", and only if there is an REU
        ; now. Only an REU keeps what is written to its address register.
        lda #REU_TEST_PATTERN
        sta REU_C64_ADDRESS
        lda REU_C64_ADDRESS
        cmp #REU_TEST_PATTERN
        bne .done               ; no REU
        lda #REU_TEST_PATTERN2
        sta REU_C64_ADDRESS
        lda REU_C64_ADDRESS
        cmp #REU_TEST_PATTERN2
        bne .done               ; no REU
        lda #1                  ; an REU: vi64 must be loaded again to use it
        sta reu_needs_reload
.done   rts

; Do record writes go to the REU's write cache? Carry set if they do.
!zone reu_routed
reu_routed
        clc                     ; no,
        lda reu_on
        beq .done               ; with no REU
        lda write_bypass
        bne .done               ; or while the cache is built (straight to disk)
        sec                     ; yes
.done   rts

; Read record rec_no into memory at io_ptr (RECORD_LEN bytes): from the
; REU if it has it, else from the drive.
!zone rec_io
rec_read
        lda reu_on
        beq .from_disk          ; no REU: from the drive
        jmp reu_read_via_table  ; with an REU (returning from there)
.from_disk
        jmp rel_read            ; from the drive (returning from there)
; Write record rec_no (write_len bytes at io_ptr): to the REU's write
; cache, or to the drive (and then into the REU's read cache, if there
; is an REU). Without an REU, the first record written after the cache
; on disk was clean marks it not clean first.
rec_write
        lda reu_on
        beq .to_disk            ; no REU: to the drive
        jmp reu_write_via_table ; with an REU (returning from there)
.to_disk
        lda disk_clean          ; is the cache on disk marked clean?
        beq .write              ; no
        lda #0                  ; yes: mark it not clean first (keeping the
        sta disk_clean          ; record's place and length)
        lda io_ptr
        pha
        lda io_ptr+1
        pha
        lda write_len
        pha
        jsr write_header_unclean ; (marked)
        pla
        sta write_len
        pla
        sta io_ptr+1
        pla
        sta io_ptr
.write  jmp rel_write           ; to the drive (returning from there)

; Bring the cache on disk fully up to date (with an REU: write out all
; the records waiting in it too). Returns with carry set on an error.
!zone sync_all
sync_all
        jsr reu_routed          ; do writes wait in the REU?
        bcs .drain              ; yes
        jmp sync                ; no: a sync is all (returning from there)
.drain  jmp drain_all_via_table ; sync, and empty the REU's queue (returning from there)

; Background work while the editor waits for a key: call the routine at
; X/Y, then redraw the header. The key wait was interrupted, so the work
; bytes it may be using are kept on the stack meanwhile.
!zone idle_run
idle_run
.first_work_byte = line_no      ; the zero page bytes kept: line_no
.last_work_byte  = scratch6     ; up to scratch6
        stx idle_routine
        sty idle_routine+1
        ldx #.first_work_byte
        ; push the work bytes, the first first
.save_byte
        lda ZERO_PAGE,x
        pha
        inx
        cpx #.last_work_byte+1
        bne .save_byte          ; push the next
        jsr .call               ; do the work
        jsr draw_header         ; show its result in the header
        ldx #.last_work_byte
        ; pull them back, the last first
.restore_byte
        pla
        sta ZERO_PAGE,x
        dex
        cpx #.first_work_byte-1
        bne .restore_byte       ; pull the next
        rts
.call   jmp (idle_routine)      ; (its rts returns to idle_run)

; Forget the records waiting in the REU (the cache file is being built
; again).
!zone reu_discard
reu_discard
        lda reu_on
        beq .done               ; no REU: nothing waits
        jmp write_cache_discard_via_table ; (returning from there)
.done   rts
