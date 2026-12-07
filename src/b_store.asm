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
; The line store: talking to the drive, the cache of REL records in
; memory, the line index, record allocation, the line being edited
; (LINE_BUF), changes and undo, and the yank register.
;======================================================================

;======================================================================
; drive I/O
;======================================================================
; Open logical file A (which is also the secondary address) on the
; drive "dev", with the name in namebuf.
!zone open_file
open_file
.file = scratch0                ; the logical file number
        sta .file
        tay                     ; the secondary address
        ldx device
        lda .file
        jsr KERNAL_SETLFS       ; ROM: file number, drive, secondary address
        lda name_len
        ldx #<name_buf
        ldy #>name_buf
        jsr KERNAL_SETNAM       ; ROM: the name
        jmp KERNAL_OPEN         ; ROM: open the file (and return from there)

; Read the drive's status message into drive_status; drive_error = its
; number (00 means all is well; then the result is zero, for a branch).
; Returns with carry set, and a "device not present" message, if the
; drive does not answer.
!zone read_drive_status
read_drive_status
.tens       = scratch0          ; the first digit, times 2
.max_len    = 38                ; the most characters kept
.number_len = 2                 ; the message starts with a two-digit number
        ldx #LF_CMD
        jsr KERNAL_CHKIN        ; ROM: read from the command channel
        bcs .no_answer          ; not possible: no drive
        lda #0
        sta IO_STATUS
        ldy #0
        ; read the message up to its RETURN, keeping what fits
.next_char
        jsr KERNAL_CHRIN        ; ROM: one character
        cmp #PET_RETURN
        beq .message_read       ; the end of the message
        cpy #.max_len
        bcs .check_status       ; no room: drop the character
        sta drive_status,y
        iny
.check_status
        lda IO_STATUS
        beq .next_char          ; no end and no error yet: read on
.message_read
        sty drive_status_len
        jsr KERNAL_CLRCHN       ; ROM: back to the keyboard
        lda IO_STATUS
        bmi .not_present        ; the drive did not answer
        lda drive_status_len
        cmp #.number_len
        bcc .not_present        ; too short for a status number
        lda drive_status        ; the number: first digit * 10 + second
        sec
        sbc #PET_ZERO
        asl
        sta .tens
        asl
        asl
        clc
        adc .tens
        clc
        adc drive_status+1
        sec
        sbc #PET_ZERO
        sta drive_error
        clc                     ; report: the drive answered
        rts
.no_answer
        jsr KERNAL_CLRCHN       ; ROM: back to the keyboard
.not_present
        ldy #0
        ; the status becomes "device not present": copy it in
.copy_message
        lda m_no_device,y
        beq .copied             ; the end of the message
        sta drive_status,y
        iny
        bne .copy_message       ; next character
.copied sty drive_status_len
        lda #DOS_NO_DRIVE
        sta drive_error
        sec                     ; report: no answer
        rts

; Send the first X bytes of dos_command to the drive's command channel.
; Returns with carry set if the channel cannot be written.
!zone send_command
send_command
.length = scratch1
        stx .length
        ldx #LF_CMD
        jsr KERNAL_CHKOUT       ; ROM: write to the command channel
        bcs .failed             ; not possible
        ldy #0
        ; send the command byte by byte
.next_byte
        cpy .length
        beq .sent               ; all sent
        lda dos_command,y
        jsr KERNAL_CHROUT       ; ROM: send one byte
        iny
        bne .next_byte          ; on to the next one
.sent   jsr KERNAL_CLRCHN       ; ROM: done; the drive carries out the command
        clc                     ; report: sent
        rts
.failed jsr KERNAL_CLRCHN       ; ROM: back to keyboard and screen
        sec                     ; report: not sent
        rts

; Point the REL file's channel at the first byte of record rec_no.
!zone rel_position
rel_position
.first_byte  = 1
.command_len = 5                ; "P", channel, record (2 bytes), byte
        lda #DOS_POSITION
        sta dos_command
        lda #DOS_CHANNEL_OFS+LF_REL
        sta dos_command+1
        lda rec_no
        sta dos_command+2
        lda rec_no+1
        sta dos_command+3
        lda #.first_byte
        sta dos_command+4
        ldx #.command_len
        jmp send_command        ; send it (and return from there)

; Read record rec_no into the memory at io_ptr: always RECORD_LEN bytes
; (the drive leaves out 0 bytes at a record's end; they are filled in).
!zone rel_read
rel_read
        jsr rel_position        ; go to the record
        ldx #LF_REL
        jsr KERNAL_CHKIN        ; ROM: read from the REL file
        lda #0
        sta IO_STATUS
        ldy #0
        ; read the record byte by byte until it ends
.next_byte
        jsr KERNAL_CHRIN        ; ROM: one byte of the record
        sta (io_ptr),y
        iny
        cpy #RECORD_LEN
        beq .done               ; a whole record read
        lda IO_STATUS
        beq .next_byte          ; the record goes on
        lda #0
        ; fill the rest of the record with 0 bytes
.fill   sta (io_ptr),y
        iny
        cpy #RECORD_LEN
        bne .fill               ; more bytes to fill
.done   jmp KERNAL_CLRCHN       ; ROM: back to the keyboard (and return)

; Write write_len bytes from io_ptr to record rec_no.
!zone rel_write
rel_write
        jsr rel_position        ; go to the record
        ldx #LF_REL
        jsr KERNAL_CHKOUT       ; ROM: write to the REL file
        ldy #0
        ; write the bytes one by one
.next_byte
        lda (io_ptr),y
        jsr KERNAL_CHROUT       ; ROM: one byte of the record
        iny
        cpy write_len
        bne .next_byte          ; more bytes to write
        jmp KERNAL_CLRCHN       ; ROM: back to keyboard and screen (and return)

; After writing a record beyond the old end of the REL file: check the
; drive's status. 00 and 50 ("record not present": the file was
; extended) are fine; anything else becomes the message, sets io_error
; and returns with carry set.
!zone check_rel_write
check_rel_write
        jsr reu_routed          ; did the record go to the REU instead?
        bcc .check              ; no: check the drive
        clc                     ; yes: it is checked when it reaches the disk
        rts
.check  jsr read_drive_status   ; what does the drive say?
        bcs .bad                ; nothing: no drive
        cmp #0
        beq .fine               ; 00: fine
        cmp #DOS_RECORD_NOT_PRESENT
        beq .fine               ; 50: the file was extended, fine
.bad    jsr message_drive_status ; show the drive's message
        lda #1
        sta io_error
        sec                     ; report: failed
        rts
.fine   clc                     ; report: fine
        rts

;======================================================================
; line cache: cache_slots line images of 256 bytes, least recently used
; first out. cache_order lists the slots from most to least recently
; used; cache_tag_low/high hold the first record of the line in each
; slot (0: empty). Without an REU the cache is the write buffer too: a
; changed line waits in its slot (cache_dirty) until the user pauses, or
; until the slot is needed for another line.
;======================================================================
!zone cache
; Empty the cache: no slot holds a record, in the order 0, 1, 2 ...
cache_init
        ldx cache_slots
        dex
        ; go through the slots from the last to the first
.next_slot
        lda #0
        sta cache_tag_low,x
        sta cache_tag_high,x
        sta cache_dirty,x
        txa
        sta cache_order,x
        dex
        bpl .next_slot          ; more slots
        rts

; Find the line whose first record is rec_no in the cache: carry clear and
; X = its slot if it is there, carry set if not.
cache_find
        ldx cache_slots
        dex
        ; look at the slots from the last to the first
.look   lda cache_tag_low,x
        cmp rec_no
        bne .next               ; not this one
        lda cache_tag_high,x
        cmp rec_no+1
        beq .found              ; this slot holds it
.next   dex
        bpl .look               ; more slots to look at
        sec                     ; report: not in the cache
        rts
.found  clc                     ; report: found
        rts

; Make slot X the most recently used (X is kept): move it to the front
; of cache_order.
cache_touch
.slot = scratch2
        stx .slot
        ldy #0
        ; find the slot's place in the order
.find   lda cache_order,y
        cmp .slot
        beq .shift              ; found at place Y
        iny
        cpy cache_slots
        bne .find               ; look further
        dey                     ; (not found: treat it as the last)
        ; move the slots in front of it one place back
.shift  cpy #0
        beq .front              ; all moved
        lda cache_order-1,y
        sta cache_order,y
        dey
        jmp .shift              ; move the next one
.front  lda .slot
        sta cache_order
        tax
        rts

; Take a slot for the line of rec_no: X = the slot. It is the least
; recently used slot whose line does not wait to be written; when every
; line waits, the least recently used one is written first.
cache_victim
        ldy cache_slots
        ; look from the least recently used slot on for one that does not wait
.look_clean
        ldx cache_order-1,y
        lda cache_dirty,x
        beq .take               ; this one does not wait: take it
        dey
        bne .look_clean         ; look at the next more recently used
        ldy cache_slots         ; all wait: the least recently used one
        ldx cache_order-1,y
        jsr slot_write_back     ; is written now
        ldy cache_slots
        ldx cache_order-1,y     ; (the slot again)
.take   lda rec_no
        sta cache_tag_low,x
        lda rec_no+1
        sta cache_tag_high,x
        rts

; Point rec_ptr at the image of the line whose first record is rec_no,
; reading its chain from the disk into the cache first if it is not
; there. rec_no is kept.
cache_get
        jsr cache_find          ; in the cache?
        bcc .hit                ; yes
        jsr cache_victim        ; no: take the least recently used slot
        txa
        pha
        clc                     ; and read the line into it
        adc cache_base
        sta image_ptr+1
        lda #0
        sta image_ptr
        jsr read_line_chain     ; read it (from the REU, or the disk)
        pla
        tax
.hit    jsr cache_touch         ; the slot is now the most recently used
        lda #0
        sta rec_ptr
        txa
        clc
        adc cache_base
        sta rec_ptr+1
        rts

; Put a copy of the line image at io_ptr in the cache, as the line whose
; first record is rec_no.
cache_put
        jsr cache_find          ; is the line in the cache already?
        bcc .have_slot          ; yes: overwrite its slot
        jsr cache_victim        ; no: take the least recently used slot
.have_slot
        jsr cache_touch         ; the slot is now the most recently used
        txa
        clc
        adc cache_base
        sta rec_ptr+1
        lda #0
        sta rec_ptr
        ldy #0
        ; copy the image byte by byte
.copy   lda (io_ptr),y
        sta (rec_ptr),y
        iny
        cpy #IMAGE_SIZE
        bne .copy               ; more bytes to copy
        lda #0                  ; it is on the disk (or the REU)
        sta cache_dirty,x
        rts

; The same, for a line whose records are not written yet: it waits in
; its slot.
cache_put_dirty
        jsr cache_put           ; into the cache
        lda #1                  ; to be written
        sta cache_dirty,x
        rts

; Write the line waiting in slot X to its records, and ask the drive
; whether that worked: if not, the line goes on waiting, and the carry
; is set (with a message). X is changed; rec_no, rec_multi, io_ptr and
; image_ptr are kept.
!zone slot_write_back
slot_write_back
        stx written_slot        ; (kept)
        lda #0                  ; it no longer waits
        sta cache_dirty,x
        txa                     ; its image
        clc
        adc cache_base
        tax
        lda rec_no              ; keep what the caller is using
        pha
        lda rec_no+1
        pha
        lda rec_multi
        pha
        lda io_ptr
        pha
        lda io_ptr+1
        pha
        lda image_ptr
        pha
        lda image_ptr+1
        pha
        stx image_ptr+1         ; the slot's image
        lda #0
        sta image_ptr
        lda io_error            ; (an earlier error is kept)
        pha
        lda #0                  ; no error in this write yet
        sta io_error
        jsr line_chain_write    ; write it
        jsr check_rel_write     ; did the drive take it?
        pla
        ldx io_error            ; did any of its records fail?
        ora io_error
        sta io_error
        txa
        beq .restore            ; no (the carry is clear)
        ldx written_slot        ; yes: the line goes on waiting
        lda #1
        sta cache_dirty,x
        sec                     ; (report it)
.restore
        pla                     ; all as it was (the carry is kept)
        sta image_ptr+1
        pla
        sta image_ptr
        pla
        sta io_ptr+1
        pla
        sta io_ptr
        pla
        sta rec_multi
        pla
        sta rec_no+1
        pla
        sta rec_no
        rts

; Write every line waiting in the cache. With sync_may_stop set, stop
; when a key is waiting. Returns with carry set if it stopped (A = 0) or
; the drive refused a line (A = 1, with a message).
!zone write_dirty_slots
write_dirty_slots
        ldx cache_slots
        dex
        ; look at the slots from the last to the first
.look   lda cache_dirty,x
        beq .next               ; this one does not wait
        lda sync_may_stop
        beq .write              ; no stopping
        lda KEYS_WAITING
        bne .stop               ; a key: stop for now
.write  txa                     ; (keeping the slot)
        pha
        jsr slot_write_back     ; write it
        pla
        tax
        bcs .failed             ; the drive refused it
.next   dex
        bpl .look               ; more slots to look at
        clc                     ; report: all written
        rts
.stop   lda #0                  ; report: stopped (not failed)
        sec
        rts
.failed lda #1                  ; report: failed
        sec
        rts

;======================================================================
; line access
;======================================================================
; Point rec_ptr at the image of line line_no: LINE_BUF if it holds that
; line, a cache slot (read from the disk on a miss), or an empty image
; for a line that has no record yet.
!zone line_ptr
line_ptr
        jsr line_ptr_common     ; LINE_BUF or an empty line?
        bcc .done               ; yes: rec_ptr is set
        jmp cache_get           ; no: the line, through the cache (and return)
.done   rts                     ; (line_ptr_tmp ends here too)

; The same, but a line that is not in the cache is read into TEMP_LINE
; and the cache is left alone (for reading many lines once, as in yank).
line_ptr_tmp
        jsr line_ptr_common     ; LINE_BUF or an empty line?
        bcc .done               ; yes: rec_ptr is set (the rts above)
        jsr cache_find          ; in the cache?
        bcs .miss               ; no
        lda #0                  ; yes: point at its slot
        sta rec_ptr
        txa
        clc
        adc cache_base
        sta rec_ptr+1
        rts
.miss   lda #<TEMP_LINE         ; read it into TEMP_LINE
        sta image_ptr
        sta rec_ptr
        lda #>TEMP_LINE
        sta image_ptr+1
        sta rec_ptr+1
        jmp read_line_chain     ; read it (from the REU, or the disk; returning from there)

; What line_ptr and line_ptr_tmp have in common. Returns with carry clear
; and rec_ptr set if the line is in LINE_BUF or has no record yet;
; otherwise with carry set and rec_no = its first record, which must be
; read.
line_ptr_common
        lda line_buf_valid
        beq .from_index         ; LINE_BUF holds no line
        lda line_no
        cmp line_buf_line
        bne .from_index         ; it holds another line
        lda line_no+1
        cmp line_buf_line+1
        bne .from_index         ; it holds another line
        lda #<LINE_BUF          ; it holds this one
        sta rec_ptr
        lda #>LINE_BUF
        sta rec_ptr+1
        clc                     ; report: rec_ptr is set
        rts
.from_index
        jsr get_line_rec        ; the line's record number
        lda rec_no
        ora rec_no+1
        bne .need_record        ; it has a record
        lda #<empty_record      ; a new line without a record: empty
        sta rec_ptr
        lda #>empty_record
        sta rec_ptr+1
        clc                     ; report: rec_ptr is set
        rts
.need_record
        sec                     ; report: the record must be read
        rts

; A = the length of line line_no.
!zone line_len
line_len
        jsr line_ptr            ; find the line's record
        ldy #IMAGE_LEN
        lda (rec_ptr),y
        rts

; A = the column of the first character that is not blank in the line
; record at rec_ptr (the last column if all are blank, 0 if it is empty).
!zone first_non_blank
first_non_blank
.length = scratch3              ; the line's length
        ldy #IMAGE_LEN
        lda (rec_ptr),y
        sta .length
        beq .empty              ; an empty line
        ldy #IMAGE_TEXT
        ; look at one character after another until one is not blank
.next_char
        lda (rec_ptr),y
        cmp #PET_SPACE
        beq .blank              ; a blank
        cmp #PET_SHIFTED_SPACE
        bne .found              ; not a (shifted) blank either: found
.blank  iny
        tya
        sec
        sbc #IMAGE_TEXT
        cmp .length
        bcc .next_char          ; more characters to look at
        lda .length             ; all blank: the last column
        sec
        sbc #1
        rts
.found  tya                     ; its column
        sec
        sbc #IMAGE_TEXT
        rts
.empty  lda #0
        rts

;======================================================================
; line index: two bytes per line, the line's first REL record (0 for a
; new line that has none yet), with LINE_MULTI set in the high byte if
; the line takes more than one record. It is saved in a chain of
; records holding up to RECORD_ENTRIES lines each; INDEX_COUNTS says how
; many each holds, and which must be written again (COUNT_DIRTY).
;======================================================================
!zone index
; Point entry_ptr at line line_no's entry in the index.
index_entry_ptr
        lda line_no             ; LINE_INDEX + 2 * line_no
        asl
        sta entry_ptr
        lda line_no+1
        rol
        sta entry_ptr+1
        clc
        lda entry_ptr
        adc #<LINE_INDEX
        sta entry_ptr
        lda entry_ptr+1
        adc #>LINE_INDEX
        sta entry_ptr+1
        rts

; rec_no = the first record of line line_no; rec_multi = LINE_MULTI if
; it takes more than one record.
get_line_rec
        jsr index_entry_ptr     ; find its entry
        ldy #0
        lda (entry_ptr),y
        sta rec_no
        iny
        lda (entry_ptr),y
        tax
        and #RECORD_NUMBER_BITS
        sta rec_no+1
        txa
        and #LINE_MULTI
        sta rec_multi
        rts

; Make rec_no (with rec_multi) the first record of line line_no, and mark
; its index record.
set_line_rec
        jsr index_entry_ptr     ; find its entry
        ldy #0
        lda rec_no
        sta (entry_ptr),y
        iny
        lda rec_no+1
        ora rec_multi
        sta (entry_ptr),y
        jsr index_find          ; which index record holds it?
        bcs .no_record          ; none yet (the index is being built)
        jmp mark_found_dirty    ; mark that one (returning from there)
.no_record
        rts

; Open line_count new, empty entries (record 0) at line line_no. Returns
; with carry set if the file would have more than MAX_LINES lines.
index_insert
.new_total = byte_count         ; the line count afterwards
        clc
        lda total_lines
        adc line_count
        sta .new_total
        lda total_lines+1
        adc line_count+1
        sta .new_total+1
        bcs .full               ; far too many
        lda #<MAX_LINES
        cmp .new_total
        lda #>MAX_LINES
        sbc .new_total+1
        bcc .full               ; more than MAX_LINES
        sec                     ; move the entries from line_no to the end
        lda total_lines         ; up by line_count places:
        sbc line_no             ; (total_lines - line_no) * 2 bytes,
        sta move_len
        lda total_lines+1
        sbc line_no+1
        sta move_len+1
        asl move_len
        rol move_len+1
        jsr index_entry_ptr     ; from line_no's entry
        lda entry_ptr
        sta move_src
        lda entry_ptr+1
        sta move_src+1
        lda line_count          ; to line_count * 2 bytes further on
        asl
        sta move_dst
        lda line_count+1
        rol
        sta move_dst+1
        clc
        lda move_dst
        adc move_src
        sta move_dst
        lda move_dst+1
        adc move_src+1
        sta move_dst+1
        jsr move_bwd            ; move them (from the end, as they overlap)
        jsr counts_insert       ; the index record there holds them too
        lda .new_total
        sta total_lines
        lda .new_total+1
        sta total_lines+1
        jsr index_entry_ptr     ; clear the new entries
        lda entry_ptr
        sta move_dst
        lda entry_ptr+1
        sta move_dst+1
        lda line_count
        asl
        sta move_len
        lda line_count+1
        rol
        sta move_len+1
        jsr mem_zero            ; record 0: no record yet
        clc                     ; report: done
        rts
.full   sec                     ; report: too many lines
        rts

; Remove line_count entries at line line_no.
index_delete
        sec                     ; move the entries after them down:
        lda total_lines         ; (total_lines - line_no - line_count) * 2 bytes,
        sbc line_no
        sta move_len
        lda total_lines+1
        sbc line_no+1
        sta move_len+1
        sec
        lda move_len
        sbc line_count
        sta move_len
        lda move_len+1
        sbc line_count+1
        sta move_len+1
        asl move_len
        rol move_len+1
        jsr index_entry_ptr     ; to line_no's entry
        lda entry_ptr
        sta move_dst
        lda entry_ptr+1
        sta move_dst+1
        lda line_count          ; from line_count * 2 bytes further on
        asl
        sta move_src
        lda line_count+1
        rol
        sta move_src+1
        clc
        lda move_src
        adc move_dst
        sta move_src
        lda move_src+1
        adc move_dst+1
        sta move_src+1
        jsr move_fwd            ; move them
        jsr counts_delete       ; the index records that held them hold fewer
        sec
        lda total_lines
        sbc line_count
        sta total_lines
        lda total_lines+1
        sbc line_count+1
        sta total_lines+1
        rts

;======================================================================
; the index records' counts (INDEX_COUNTS), and memory moves (move_src,
; move_dst, move_len)
;======================================================================
; Mark the index records that hold the entries of lines line_no to
; line_no + line_count - 1 (line_no and line_count are kept).
!zone mark_range_dirty
mark_range_dirty
        lda line_count
        ora line_count+1
        beq .done               ; no lines: nothing to mark
        jsr index_find          ; the record of the first line
        bcs .done               ; (no records)
        clc                     ; the first line after them
        lda line_no
        adc line_count
        sta find_end
        lda line_no+1
        adc line_count+1
        sta find_end+1
        ; mark each record from the first on, until one reaches past the
        ; last line
.mark_next
        jsr mark_found_dirty    ; mark this one
        jsr found_count         ; the first line after it
        clc
        adc find_first
        sta find_first
        bcc .compare            ; no carry into the high byte
        inc find_first+1
.compare
        lda find_first          ; past the last line?
        cmp find_end
        lda find_first+1
        sbc find_end+1
        bcs .done               ; yes: all marked
        jsr found_next          ; no: on to the next record
        jmp .mark_next          ; (and see to it)
.done   rts

; find_page = the index record that holds line line_no, find_first = the
; first line it holds. A line after the last (line_no = total_lines)
; goes into the last record. Returns with carry set if the index has no
; records. A search starts from the record found last time when that
; one does not come after the line (find_valid), so going through the
; lines in order is quick.
!zone index_find
index_find
        lda index_chain_len
        ora index_chain_len+1
        bne .has_records        ; there are records
        sec                     ; report: none
        rts
.has_records
        lda find_valid          ; can it start from the last record found?
        beq .from_start         ; no: nothing found yet
        lda line_no
        cmp find_first
        lda line_no+1
        sbc find_first+1
        bcs .search             ; yes: the line is not before it
.from_start
        lda #0                  ; from the first record, and line 0
        sta find_page
        sta find_page+1
        sta find_first
        sta find_first+1
.search jsr found_count_ptr     ; its count
        jsr hidden_ram_on       ; (the counts are under the I/O chips)
        ; one record after another, until one holds the line
.next_record
        ldy #0
        lda (count_ptr),y       ; the first line after this record
        and #COUNT_BITS
        clc
        adc find_first
        sta find_end
        lda find_first+1
        adc #0
        sta find_end+1
        lda line_no             ; is the line before that?
        cmp find_end
        lda line_no+1
        sbc find_end+1
        bcc .found              ; yes: this record holds it
        clc                     ; no: is this the last record?
        lda find_page
        adc #1
        tax
        lda find_page+1
        adc #0
        cpx index_chain_len
        bne .on_to_next         ; no
        cmp index_chain_len+1
        beq .found              ; yes: the line goes after its lines
.on_to_next
        stx find_page           ; on to the next record
        sta find_page+1
        lda find_end
        sta find_first
        lda find_end+1
        sta find_first+1
        inc count_ptr
        bne .next_record        ; no carry into the high byte
        inc count_ptr+1
        jmp .next_record        ; (with the carry)
.found  jsr hidden_ram_off      ; (the KERNAL and I/O back)
        lda #1                  ; it can be the start of the next search
        sta find_valid
        clc                     ; report: found
        rts

; find_page one record on.
!zone found_steps
found_next
        inc find_page
        bne .done               ; no carry into the high byte
        inc find_page+1
.done   rts
; find_page one record back.
found_back
        lda find_page
        bne .low_byte_only      ; no borrow from the high byte
        dec find_page+1
.low_byte_only
        dec find_page
        rts
; chain_list = the index's chain list.
use_index_list
        lda #<INDEX_CHAIN_LIST
        sta chain_list
        lda #>INDEX_CHAIN_LIST
        sta chain_list+1
        rts

; Point count_ptr at index record find_page's count.
!zone found_count
found_count_ptr
        clc
        lda find_page
        adc #<INDEX_COUNTS
        sta count_ptr
        lda find_page+1
        adc #>INDEX_COUNTS
        sta count_ptr+1
        rts
; A = the lines index record find_page holds.
found_count
        jsr found_count_ptr     ; find its count
        jsr hidden_ram_on       ; (the counts are under the I/O chips)
        ldy #0
        lda (count_ptr),y
        tax
        jsr hidden_ram_off      ; (the KERNAL and I/O back)
        txa
        and #COUNT_BITS
        rts
; Index record find_page holds A lines now, and is to be written.
set_found_count
        ora #COUNT_DIRTY
        tax
        jsr found_count_ptr     ; find its count
        jsr hidden_ram_on       ; (the counts are under the I/O chips)
        txa
        ldy #0
        sta (count_ptr),y
        jmp hidden_ram_off      ; (the KERNAL and I/O back; returning from there)
; Mark index record find_page to be written.
mark_found_dirty
        jsr found_count_ptr     ; find its count
        jsr hidden_ram_on       ; (the counts are under the I/O chips)
        ldy #0
        lda (count_ptr),y
        ora #COUNT_DIRTY
        sta (count_ptr),y
        jmp hidden_ram_off      ; (the KERNAL and I/O back; returning from there)
; Lines line_no to line_no + line_count - 1 were put into the index (the
; counts are still those from before): the record that holds line_no
; holds them too. A record that would hold more than RECORD_ENTRIES is
; split into records of RECORD_ENTRIES, with the last two sharing what
; is left; the new records are added to the chain after it, with no
; record number yet (sync takes them). When the chain's list has no
; room for them, the index is packed first.
!zone counts_insert
counts_insert
        lda line_count
        ora line_count+1
        beq .done               ; no lines
        lda #0                  ; (the counts change: searches start afresh)
        sta find_valid
        lda index_chain_len
        ora index_chain_len+1
        bne .find               ; the index has records
        lda #0                  ; it has none: one record to start with
        sta find_page
        sta find_page+1
        lda #1
        sta list_gap
        lda #0
        sta list_gap+1
        jsr list_open           ; (made, holding no lines)
.find   jsr index_find          ; the record that holds line_no
        jsr found_count         ; it will hold its lines and the new ones
        clc
        adc line_count
        sta piece_left
        lda line_count+1
        adc #0
        sta piece_left+1
        bne .split              ; far too many for one record
        lda piece_left
        cmp #RECORD_ENTRIES+1
        bcs .split              ; too many for one record
        jsr set_found_count     ; they fit: that is all
.done   rts
.split  jsr pieces_needed       ; list_gap = the records it takes more
        clc                     ; is there room in the list for them?
        lda index_chain_len
        adc list_gap
        tax
        lda index_chain_len+1
        adc list_gap+1
        cpx #<(INDEX_LIST_MAX+1)
        sbc #>(INDEX_LIST_MAX+1)
        bcc .room               ; yes
        jsr index_pack          ; no: pack the index first,
        lda #0
        sta find_valid
        jmp .find               ; and start again
.room   inc find_page           ; the new records go after it
        bne .open               ; (no carry into the high byte)
        inc find_page+1
.open   jsr list_open           ; (made)
        clc                     ; the record after them gets a new link
        lda find_page
        adc list_gap
        sta find_page
        lda find_page+1
        adc list_gap+1
        sta find_page+1
        jsr mark_back_dirty     ; (marked, if there is one)
        sec                     ; back to the record that is split
        lda find_page
        sbc list_gap
        sta find_page
        lda find_page+1
        sbc list_gap+1
        sta find_page+1
        jsr found_back          ; (one back)
        ; give each record RECORD_ENTRIES while more than two records'
        ; worth is left
.next_piece
        lda piece_left+1
        bne .full_piece         ; many left
        lda piece_left
        cmp #2*RECORD_ENTRIES+1
        bcc .last_two           ; no more than two records' worth
.full_piece
        lda #RECORD_ENTRIES     ; a full record
        jsr set_found_count     ; (given)
        sec
        lda piece_left
        sbc #RECORD_ENTRIES
        sta piece_left
        lda piece_left+1
        sbc #0
        sta piece_left+1
        jsr found_next          ; on to the next
        jmp .next_piece         ; (and see to it)
.last_two
        lsr                     ; half of what is left,
        jsr set_found_count     ; (given)
        inc find_page           ; and the rest to the last
        bne .rest               ; (no carry into the high byte)
        inc find_page+1
.rest   lda piece_left
        lsr
        sta piece_left+1        ; (the half, for a moment)
        sec
        lda piece_left
        sbc piece_left+1
        jsr set_found_count     ; (given)
        lda #0                  ; (find_page has moved on: searches start afresh)
        sta find_valid
        rts

; list_gap = the records more than one that piece_left lines take when
; split as counts_insert does (piece_left is over RECORD_ENTRIES): one
; for every RECORD_ENTRIES past two records' worth, and one.
pieces_needed
        lda #1                  ; the last two take one more
        sta list_gap
        lda #0
        sta list_gap+1
        lda piece_left          ; count down a copy
        sta find_end
        lda piece_left+1
        sta find_end+1
        ; one more record for every RECORD_ENTRIES while more than two
        ; records' worth is left
.count  lda find_end+1
        bne .one_more           ; many left
        lda find_end
        cmp #2*RECORD_ENTRIES+1
        bcc .counted            ; no more than two records' worth
.one_more
        inc list_gap            ; one more record
        bne .take               ; (no carry into the high byte)
        inc list_gap+1
.take   sec
        lda find_end
        sbc #RECORD_ENTRIES
        sta find_end
        lda find_end+1
        sbc #0
        sta find_end+1
        jmp .count              ; and see again
.counted
        rts

; Mark the index record at find_page to be written, if there is one (a
; record past the last is not).
mark_back_dirty
        lda find_page
        cmp index_chain_len
        lda find_page+1
        sbc index_chain_len+1
        bcs .none               ; past the last: none
        jmp mark_found_dirty    ; mark it (returning from there)
.none   rts

; Lines line_no to line_no + line_count - 1 leave the index (the counts
; are still those from before): the records that held them hold fewer.
; A record left with none is taken out of the chain and given back; then
; a record is joined to its neighbour when the two hold no more than
; RECORD_ENTRIES lines together.
!zone counts_delete
counts_delete
        lda line_count
        ora line_count+1
        bne .some               ; there are lines
        rts                     ; none
.some   jsr index_find          ; the record of the first line
        lda #0                  ; (the counts change: searches start afresh)
        sta find_valid
        sec                     ; the first line's place in it
        lda line_no
        sbc find_first
        sta delete_offset
        lda line_count          ; the lines to take out
        sta delete_left
        lda line_count+1
        sta delete_left+1
        lda find_page           ; where it started
        sta first_empty
        lda find_page+1
        sta first_empty+1
        lda #0                  ; no records emptied yet
        sta empties
        sta empties+1
        ; take lines out of one record after another
.next_record
        jsr found_count         ; the lines it has after the first one taken
        sec
        sbc delete_offset
        sta piece_left          ; (how many can go from this record)
        lda delete_left+1
        bne .take_all           ; more lines to take than that
        lda delete_left
        cmp piece_left
        bcs .take_all           ; at least that many to take
        sta piece_left          ; fewer: only those
.take_all
        jsr found_count         ; what is left in it
        sec
        sbc piece_left
        pha
        jsr set_found_count     ; (it has to be written)
        sec                     ; that many fewer to take
        lda delete_left
        sbc piece_left
        sta delete_left
        lda delete_left+1
        sbc #0
        sta delete_left+1
        lda #0                  ; the next record from its first line
        sta delete_offset
        pla                     ; is it empty now?
        bne .kept               ; no
        lda empties             ; yes: is it the first emptied?
        ora empties+1
        bne .count_empty        ; no: they follow each other
        lda find_page           ; yes: the run of emptied records starts here
        sta first_empty
        lda find_page+1
        sta first_empty+1
.count_empty
        inc empties             ; one more emptied
        bne .kept               ; (no carry into the high byte)
        inc empties+1
.kept   lda delete_left
        ora delete_left+1
        beq .counted            ; all taken out
        jsr found_next          ; on to the next record
        jmp .next_record        ; (and see to it)
.counted
        lda empties
        ora empties+1
        beq .join               ; no record emptied: on to joining
        ; give back the emptied records' records, one by one
        lda first_empty
        sta page_no
        lda first_empty+1
        sta page_no+1
        jsr use_index_list      ; (the index's chain)
        lda empties
        sta list_gap
        lda empties+1
        sta list_gap+1
        ; one emptied record after another
.give_back
        jsr chain_get           ; its record (0: it had none yet)
        jsr rec_free            ; given back
        inc page_no             ; on to the next
        bne .counted_down       ; (no carry into the high byte)
        inc page_no+1
.counted_down
        lda list_gap
        bne .gap_low_byte       ; one less: only the low byte changes
        dec list_gap+1
.gap_low_byte
        dec list_gap
        lda list_gap
        ora list_gap+1
        bne .give_back          ; more to give back
        lda first_empty         ; take them out of the list
        sta find_page
        lda first_empty+1
        sta find_page+1
        lda empties
        sta list_gap
        lda empties+1
        sta list_gap+1
        jsr list_close          ; (taken out)
        jsr mark_back_dirty     ; the records on each side get new links:
        jsr mark_before_dirty   ; (and the one before)
.join   lda first_empty         ; join records around where lines went:
        sta find_page
        lda first_empty+1
        sta find_page+1
        jsr mark_before_back    ; from the one before, if there is one,
        jsr join_next           ; with the next ones,
        jsr found_next          ; and from the one after it
        jmp join_next           ; with the next ones (returning from there)

; Mark the index record before find_page to be written, if there is one.
; find_page is kept.
mark_before_dirty
        lda find_page
        ora find_page+1
        beq .none               ; find_page is the first: none
        jsr mark_before_back    ; one back,
        jsr mark_found_dirty    ; marked,
        inc find_page           ; and forward again
        bne .none               ; (no carry into the high byte)
        inc find_page+1
.none   rts
; One record back, if find_page is not the first.
mark_before_back
        lda find_page
        ora find_page+1
        beq .first              ; the first: stay
        jsr found_back          ; (one back)
.first  rts

; Join index record find_page and the one after it when they hold no
; more than RECORD_ENTRIES lines together, and then the joined one and
; the one after that, as long as they fit. The joined records' records
; are given back.
!zone join_next
join_next
        clc                     ; is there a record after it?
        lda find_page
        adc #1
        tax
        lda find_page+1
        adc #0
        cpx index_chain_len
        sbc index_chain_len+1
        bcs .done               ; no
        jsr found_count         ; how many lines the two hold
        sta piece_left
        jsr found_next          ; (the second)
        jsr found_count         ; and the second's
        clc
        adc piece_left
        sta piece_left
        jsr found_back          ; (back to the first)
        lda piece_left          ; do they fit into one?
        cmp #RECORD_ENTRIES+1
        bcs .done               ; no
        jsr set_found_count     ; yes: the first holds them all
        inc find_page           ; the second leaves the chain:
        bne .second             ; (no carry into the high byte)
        inc find_page+1
.second lda find_page
        sta page_no
        lda find_page+1
        sta page_no+1
        jsr use_index_list      ; (the index's chain)
        jsr chain_get           ; its record (0: none yet)
        jsr rec_free            ; is given back
        lda #1
        sta list_gap
        lda #0
        sta list_gap+1
        jsr list_close          ; and it is taken out of the list
        jsr mark_back_dirty     ; the record after it gets a new link
        jsr found_back          ; back to the joined one
        jmp join_next           ; and see whether the next fits too
.done   rts

; Open list_gap entries at place find_page of the index's lists: no
; record number, no lines; the entries from there on (and the list's
; closing 0) move up.
!zone list_open
list_open
        jsr list_tail_size      ; move_len = the chain entries from there on
        jsr list_chain_ptr      ; from find_page's entry
        lda chain_ptr
        sta move_src
        lda chain_ptr+1
        sta move_src+1
        jsr gap_bytes           ; to list_gap entries further on
        jsr hidden_ram_on       ; (the lists are under the KERNAL and I/O)
        jsr move_bwd            ; (moved, from the end, as they overlap)
        jsr list_chain_ptr      ; clear the new entries
        lda chain_ptr
        sta move_dst
        lda chain_ptr+1
        sta move_dst+1
        lda list_gap
        asl
        sta move_len
        lda list_gap+1
        rol
        sta move_len+1
        jsr mem_zero            ; (no record numbers)
        jsr hidden_ram_off      ; (the KERNAL and I/O back)
        lda #1                  ; some records have no number yet
        sta index_holes
        jsr list_counts_size    ; the counts from there on
        jsr found_count_ptr     ; from find_page's count
        lda count_ptr
        sta move_src
        lda count_ptr+1
        sta move_src+1
        clc                     ; to list_gap counts further on
        lda count_ptr
        adc list_gap
        sta move_dst
        lda count_ptr+1
        adc list_gap+1
        sta move_dst+1
        jsr hidden_ram_on       ; (the counts are under the I/O chips)
        jsr move_bwd            ; (moved)
        jsr found_count_ptr     ; clear the new counts
        lda count_ptr
        sta move_dst
        lda count_ptr+1
        sta move_dst+1
        lda list_gap
        sta move_len
        lda list_gap+1
        sta move_len+1
        jsr mem_zero            ; (no lines)
        jsr hidden_ram_off      ; (the KERNAL and I/O back)
        clc                     ; the list is longer
        lda index_chain_len
        adc list_gap
        sta index_chain_len
        lda index_chain_len+1
        adc list_gap+1
        sta index_chain_len+1
        rts

; Take list_gap entries out of the index's lists at place find_page: the
; entries after them (and the list's closing 0) move down.
list_close
        clc                     ; from the entry after the gap
        lda find_page
        adc list_gap
        sta find_end
        lda find_page+1
        adc list_gap+1
        sta find_end+1
        sec                     ; the chain entries from there on, and the
        lda index_chain_len     ; closing 0: (length - that + 1) * 2 bytes
        sbc find_end
        sta move_len
        lda index_chain_len+1
        sbc find_end+1
        sta move_len+1
        inc move_len            ; (the closing 0)
        bne .close_bytes        ; no carry into the high byte
        inc move_len+1
.close_bytes
        asl move_len
        rol move_len+1
        jsr list_chain_ptr      ; to find_page's entry
        lda chain_ptr
        sta move_dst
        lda chain_ptr+1
        sta move_dst+1
        jsr gap_source          ; from list_gap entries further on
        jsr hidden_ram_on       ; (the lists are under the KERNAL and I/O)
        jsr move_fwd            ; (moved)
        jsr hidden_ram_off      ; (the KERNAL and I/O back)
        sec                     ; the counts after the gap:
        lda index_chain_len     ; length - that
        sbc find_end
        sta move_len
        lda index_chain_len+1
        sbc find_end+1
        sta move_len+1
        jsr found_count_ptr     ; to find_page's count
        lda count_ptr
        sta move_dst
        lda count_ptr+1
        sta move_dst+1
        clc                     ; from list_gap counts further on
        lda count_ptr
        adc list_gap
        sta move_src
        lda count_ptr+1
        adc list_gap+1
        sta move_src+1
        jsr hidden_ram_on       ; (the counts are under the I/O chips)
        jsr move_fwd            ; (moved)
        jsr hidden_ram_off      ; (the KERNAL and I/O back)
        sec                     ; the list is shorter
        lda index_chain_len
        sbc list_gap
        sta index_chain_len
        lda index_chain_len+1
        sbc list_gap+1
        sta index_chain_len+1
        rts

; chain_ptr = INDEX_CHAIN + 2 * find_page: find_page's list entry.
list_chain_ptr
        lda find_page
        asl
        sta chain_ptr
        lda find_page+1
        rol
        sta chain_ptr+1
        clc
        lda chain_ptr
        adc #<INDEX_CHAIN
        sta chain_ptr
        lda chain_ptr+1
        adc #>INDEX_CHAIN
        sta chain_ptr+1
        rts
; move_dst = move_src + 2 * list_gap.
gap_bytes
        lda list_gap
        asl
        sta move_dst
        lda list_gap+1
        rol
        sta move_dst+1
        clc
        lda move_dst
        adc move_src
        sta move_dst
        lda move_dst+1
        adc move_src+1
        sta move_dst+1
        rts
; move_src = move_dst + 2 * list_gap.
gap_source
        lda list_gap
        asl
        sta move_src
        lda list_gap+1
        rol
        sta move_src+1
        clc
        lda move_src
        adc move_dst
        sta move_src
        lda move_src+1
        adc move_dst+1
        sta move_src+1
        rts
; move_len = the bytes of the chain entries from find_page on, and the
; list's closing 0: (length - find_page + 1) * 2.
list_tail_size
        jsr list_counts_size    ; (length - find_page)
        inc move_len            ; and the closing 0
        bne .to_bytes           ; (no carry into the high byte)
        inc move_len+1
.to_bytes
        asl move_len
        rol move_len+1
        rts
; move_len = the counts from find_page on: length - find_page.
list_counts_size
        sec
        lda index_chain_len
        sbc find_page
        sta move_len
        lda index_chain_len+1
        sbc find_page+1
        sta move_len+1
        rts

; When editing has left the index with more records than packed it
; would need, by more than one in 2^PACK_SLACK_SHIFT, pack it, so that
; the next open reads fewer (quitting does this). A few records more are
; not worth it: packing writes every record from the first one that
; changes on.
!zone pack_if_loose
pack_if_loose
        clc                     ; the records it would need packed: (lines +
        lda total_lines         ; RECORD_ENTRIES - 1) / RECORD_ENTRIES
        adc #RECORD_ENTRIES-1
        sta entry_number
        lda total_lines+1
        adc #0
        sta entry_number+1
        jsr index_rec_of_entry  ; (worked out)
        lda dirty_rec           ; and the slack it may have: a share of that
        sta entry_number
        lda dirty_rec+1
        sta entry_number+1
        ldx #PACK_SLACK_SHIFT
        ; halve it PACK_SLACK_SHIFT times
.halve  lsr entry_number+1
        ror entry_number
        dex
        bne .halve              ; once more
        clc                     ; the most records it may have
        lda dirty_rec
        adc entry_number
        sta entry_number
        lda dirty_rec+1
        adc entry_number+1
        sta entry_number+1
        lda entry_number        ; has it more?
        cmp index_chain_len
        lda entry_number+1
        sbc index_chain_len+1
        bcs .done               ; no: leave it
        ldx #<m_packing
        ldy #>m_packing
        jsr message_now         ; "packing the index..." while it works
        jmp index_pack          ; yes: pack it (returning from there)
.done   rts

; Pack the index: every record holds RECORD_ENTRIES lines, but the last
; (total_lines in all). The records it no longer needs are given back;
; those it needs more have no number yet (sync takes them). The records
; from the first one whose lines change on are to be written; those
; before it hold the same lines as before.
!zone index_pack
index_pack
        clc                     ; the records it needs: (lines +
        lda total_lines         ; RECORD_ENTRIES - 1) / RECORD_ENTRIES
        adc #RECORD_ENTRIES-1
        sta entry_number
        lda total_lines+1
        adc #0
        sta entry_number+1
        jsr index_rec_of_entry  ; (worked out)
        jsr use_index_list      ; (the index's chain)
        ; give back its records past those, the last first
.trim   lda dirty_rec           ; has it more?
        cmp index_chain_len
        lda dirty_rec+1
        sbc index_chain_len+1
        bcs .grow               ; no
        ldx #CHAIN_INDEX        ; yes:
        jsr chain_shorten       ; one record fewer
        jmp .trim               ; and see again
        ; add entries with no record number until it has as many
.grow   lda index_chain_len     ; has it as many?
        cmp dirty_rec
        lda index_chain_len+1
        sbc dirty_rec+1
        bcs .count              ; yes
        lda index_chain_len     ; no: one more, with no number,
        sta page_no
        sta find_page
        lda index_chain_len+1
        sta page_no+1
        sta find_page+1
        lda #0                  ; and no lines yet
        jsr set_found_count     ; (so that it changes)
        lda #0
        sta rec_no
        sta rec_no+1
        jsr chain_append        ; (added)
        inc index_chain_len
        bne .grow               ; and see again (no carry into the high byte)
        inc index_chain_len+1
        jmp .grow               ; (with the carry)
.count  lda #1                  ; some records may have no number yet
        sta index_holes
        lda #0                  ; give each record its count, from the first
        sta find_page
        sta find_page+1
        sta find_valid
        sta pack_changed        ; (no record has changed yet)
        lda total_lines
        sta piece_left
        lda total_lines+1
        sta piece_left+1
        ; RECORD_ENTRIES to each record, while more are left
.next_count
        lda piece_left+1
        bne .full               ; many left
        lda piece_left
        cmp #RECORD_ENTRIES+1
        bcc .last               ; the last record's
.full   lda #RECORD_ENTRIES     ; a full record
        jsr .give               ; (given)
        sec
        lda piece_left
        sbc #RECORD_ENTRIES
        sta piece_left
        lda piece_left+1
        sbc #0
        sta piece_left+1
        jsr found_next          ; on to the next
        jmp .next_count         ; (and see to it)
.last                           ; the rest goes to the last record (on into .give)
; Give record find_page A lines; it is to be written if it held another
; number, or if a record before it changed (then its lines are others).
.give   sta pack_count          ; (kept)
        lda pack_changed
        bne .changed            ; one before it changed: so does it
        jsr found_count         ; did it hold as many?
        cmp pack_count
        beq .same               ; yes: the same lines; leave it
        lda #1                  ; no: it changes, and the ones after it
        sta pack_changed
.changed
        lda pack_count
        jmp set_found_count     ; (returning from there)
.same   rts

; dirty_rec = the record (from 0) that holds entry entry_number of the
; free stack, or of a packed index: the entry divided by RECORD_ENTRIES.
; entry_number is used up.
!zone index_rec_of_entry
index_rec_of_entry
        lda #0                  ; the remainder
        ldx #16
        ; divide: one step for each bit of the entry number, the highest
        ; first; the quotient's bits come in at the bottom
.divide_step
        asl entry_number        ; the next bit into the remainder
        rol entry_number+1
        rol
        cmp #RECORD_ENTRIES     ; does RECORD_ENTRIES fit into it?
        bcc .next_bit           ; no: the quotient's bit is 0
        sbc #RECORD_ENTRIES     ; yes: take it away,
        inc entry_number        ; and the quotient's bit is 1
.next_bit
        dex
        bne .divide_step        ; the next bit
        lda entry_number
        sta dirty_rec
        lda entry_number+1
        sta dirty_rec+1
        rts

; The free stack matches the disk: nothing of it to save.
clear_dirty
        lda #NOTHING_MOVED
        sta free_dirty
        sta free_dirty+1
        rts

; One bit set, for bit numbers 0 to 7.
bit_masks
        !byte %00000001, %00000010, %00000100, %00001000
        !byte %00010000, %00100000, %01000000, %10000000

; Copy move_len bytes from move_src to move_dst, first byte first (for
; overlapping areas the destination must be lower). The pointers are
; used up.
!zone move
move_fwd
        ldy #0
        ldx move_len+1
        beq .rest               ; less than 256 bytes
        ; copy whole pages of 256 bytes
.page   lda (move_src),y
        sta (move_dst),y
        iny
        bne .page               ; more bytes of this page
        inc move_src+1
        inc move_dst+1
        dex
        bne .page               ; more pages
.rest   ldx move_len
        beq .done               ; no bytes left over
        ; copy the bytes left over
.byte   lda (move_src),y
        sta (move_dst),y
        iny
        dex
        bne .byte               ; more bytes
.done   rts

; Copy move_len bytes from move_src to move_dst, last byte first (for
; overlapping areas where the destination is higher).
!zone move_bwd
move_bwd
        clc                     ; start from the ends: the last page first
        lda move_src+1
        adc move_len+1
        sta move_src+1
        clc
        lda move_dst+1
        adc move_len+1
        sta move_dst+1
        ldy move_len
        beq .pages              ; no odd bytes
        ; copy the odd bytes at the end, last first
.byte   dey
        lda (move_src),y
        sta (move_dst),y
        cpy #0
        bne .byte               ; more odd bytes
.pages  ldx move_len+1
        beq .done               ; no whole pages
        ; copy whole pages, last page first
.page   dec move_src+1
        dec move_dst+1
        ldy #LAST_IN_PAGE
        ; copy the page's bytes, last first
.page_byte
        lda (move_src),y
        sta (move_dst),y
        dey
        cpy #LAST_IN_PAGE
        bne .page_byte          ; more bytes of this page
        dex
        bne .page               ; more pages
.done   rts

; Clear move_len bytes from move_dst on.
!zone mem_zero
mem_zero
        lda #0
        ldy #0
        ldx move_len+1
        beq .rest               ; less than 256 bytes
        ; clear whole pages of 256 bytes
.page   sta (move_dst),y
        iny
        bne .page               ; more bytes of this page
        inc move_dst+1
        dex
        bne .page               ; more pages
.rest   ldx move_len
        beq .done               ; no bytes left over
        ; clear the bytes left over
.byte   sta (move_dst),y
        iny
        dex
        bne .byte               ; more bytes
.done   rts

;======================================================================
; record allocation: records given back are kept on the free stack
; (FREE_STACK, free_count entries); new ones come from high_water up.
;======================================================================
!zone record_allocation
; Point entry_ptr at the free stack's next place: FREE_STACK + 2 * free_count.
free_entry_ptr
        lda free_count
        asl
        sta entry_ptr
        lda free_count+1
        rol
        sta entry_ptr+1
        clc
        lda entry_ptr
        adc #<FREE_STACK
        sta entry_ptr
        lda entry_ptr+1
        adc #>FREE_STACK
        sta entry_ptr+1
        rts

; rec_no = a record: one given back earlier, else a new one. Returns
; with carry set if the REL file is full.
rec_alloc
        lda free_count
        ora free_count+1
        beq .new                ; nothing on the free stack
        lda free_count          ; take the top of the free stack
        bne .low_byte_only      ; one less: only the low byte changes
        dec free_count+1
.low_byte_only
        dec free_count
        lda free_count          ; the free stack's record that held it now holds
        cmp free_dirty          ; one fewer: it is saved again (free_dirty is
        lda free_count+1        ; kept as the lowest changed place)
        sbc free_dirty+1
        bcs .take               ; a lower place has changed already
        lda free_count
        sta free_dirty
        lda free_count+1
        sta free_dirty+1
.take   jsr free_entry_ptr      ; where it is
        jsr hidden_ram_on       ; (the free stack is under the I/O chips)
        ldy #0
        lda (entry_ptr),y
        sta rec_no
        iny
        lda (entry_ptr),y
        sta rec_no+1
        jsr hidden_ram_off      ; (the KERNAL and I/O back)
        clc                     ; report: a record
        rts
.new    lda high_water+1        ; a new record from the high-water mark
        cmp #REC_NUMBER_LIMIT
        bcs .full               ; no record numbers left: the REL file is full
        lda high_water
        sta rec_no
        lda high_water+1
        sta rec_no+1
        inc high_water
        bne .taken              ; no carry into the high byte
        inc high_water+1
.taken  clc                     ; report: a record
        rts
.full   sec                     ; report: the REL file is full
        rts

; Give record rec_no back for later use (dropped if the free stack is full).
rec_free
        lda rec_no
        ora rec_no+1
        beq .done               ; record 0: no record at all
        lda free_count
        cmp #<FREE_MAX
        lda free_count+1
        sbc #>FREE_MAX
        bcs .done               ; the free stack is full: drop it
        jsr free_entry_ptr      ; the next place on the free stack
        jsr hidden_ram_on       ; (the free stack is under the I/O chips)
        ldy #0
        lda rec_no
        sta (entry_ptr),y
        iny
        lda rec_no+1
        sta (entry_ptr),y
        jsr hidden_ram_off      ; (the KERNAL and I/O back)
        lda free_count          ; keep the lowest changed place of the free
        cmp free_dirty          ; stack, so that only that part is saved
        lda free_count+1
        sbc free_dirty+1
        bcs .count_it           ; a lower place has changed already
        lda free_count
        sta free_dirty
        lda free_count+1
        sta free_dirty+1
.count_it
        inc free_count
        bne .done               ; no carry into the high byte
        inc free_count+1
.done   rts

;======================================================================
; the chains of the index and the free stack: the list of each chain's
; records is kept in the RAM under the KERNAL ROM (see INDEX_CHAIN).
; chain_list points at the list being worked on (at its leading 0);
; page_no is a record's place in its chain (from 0).
;======================================================================
!zone chain_lists
; Point chain_ptr at the entry before record page_no's in the list:
; then (chain_ptr),ENTRY_BEFORE is the record before it (0: none),
; (chain_ptr),ENTRY_THIS the record itself and (chain_ptr),ENTRY_AFTER
; the record after it (0: none).
chain_entry_ptr
        lda page_no             ; chain_list + 2 * page_no
        asl
        sta chain_ptr
        lda page_no+1
        rol
        sta chain_ptr+1
        clc
        lda chain_ptr
        adc chain_list
        sta chain_ptr
        lda chain_ptr+1
        adc chain_list+1
        sta chain_ptr+1
        rts

; rec_no = record page_no of the chain.
chain_get
        jsr chain_entry_ptr     ; find its entry
        jsr hidden_ram_on       ; (the list is in the RAM under the KERNAL)
        ldy #ENTRY_THIS
        lda (chain_ptr),y
        sta rec_no
        iny
        lda (chain_ptr),y
        sta rec_no+1
        jmp hidden_ram_off      ; (the KERNAL back; returning from there)

; End the list before record page_no: its entry becomes 0.
chain_cut
        jsr chain_entry_ptr     ; find its entry
        lda #0
        ldy #ENTRY_THIS
        sta (chain_ptr),y
        iny
        sta (chain_ptr),y
        rts

; Make rec_no record page_no of the chain, its last (a 0 after it).
chain_append
        jsr chain_entry_ptr     ; find its entry
        ldy #ENTRY_THIS
        lda rec_no
        sta (chain_ptr),y
        iny
        lda rec_no+1
        sta (chain_ptr),y
        lda #0                  ; no record after it
        iny
        sta (chain_ptr),y
        iny
        sta (chain_ptr),y
        rts

; Make chain X (CHAIN_INDEX or CHAIN_FREE: its length is chain_lengths,X)
; one record longer: a record from rec_alloc goes after its last.
; page_no = that record's place. Returns with carry set if the REL file
; is full.
chain_lengthen
        jsr rec_alloc           ; a record
        bcs .not_lengthened     ; none: the REL file is full
        lda chain_lengths,x     ; its place: after the last
        sta page_no
        lda chain_lengths+1,x
        sta page_no+1
        jsr chain_append        ; (it goes into the list)
        inc chain_lengths,x     ; one record more
        bne .lengthened         ; no carry into the high byte
        inc chain_lengths+1,x
.lengthened
        clc                     ; report: done
.not_lengthened
        rts

; Make chain X one record shorter: its last record is given back to
; the free stack. page_no = the place that record had.
chain_shorten
        lda chain_lengths,x     ; one record fewer
        bne .low_byte_only      ; only the low byte changes
        dec chain_lengths+1,x
.low_byte_only
        dec chain_lengths,x
        lda chain_lengths,x     ; the last record's place
        sta page_no
        lda chain_lengths+1,x
        sta page_no+1
        jsr chain_get           ; which record it is
        jsr chain_cut           ; the list ends before it
        jmp rec_free            ; and it is given back (returning from there)

; Both chains empty: their lists hold their leading 0s and their closing
; 0s only.
chains_reset
        lda #0
        ldx #2*ENTRY_SIZE-1
        ; clear each list's first two entries, byte by byte
.clear  sta INDEX_CHAIN_LIST,x
        sta FREE_CHAIN_LIST,x
        dex
        bpl .clear              ; the byte before
        sta index_chain_len
        sta index_chain_len+1
        sta free_chain_len
        sta free_chain_len+1
        sta find_valid          ; nothing found yet
        sta index_holes         ; no list entries without a record
        rts

;======================================================================
; line chains: a line is kept in the cache file as a chain of records,
; each holding up to PIECE_TEXT characters and the numbers of the
; line's record before it and after it (0: none). In memory a line is a
; line image: flags, length, text, and the list of its records.
;======================================================================
; Read the line whose first record is rec_no into the line image at
; image_ptr: the text of every record of its chain, its flags, its
; length and its chain list. rec_no is kept.
!zone read_line_chain
read_line_chain
        lda rec_no              ; keep rec_no
        pha
        lda rec_no+1
        pha
        lda #0                  ; no flags, no text, no records yet
        ldy #IMAGE_FLAGS
        sta (image_ptr),y
        ldy #IMAGE_LEN
        sta (image_ptr),y
        ldy #IMAGE_CHAIN+2*MAX_PIECES-1
        ; clear the chain list, from its end
.clear_chain
        sta (image_ptr),y
        dey
        cpy #IMAGE_CHAIN-1
        bne .clear_chain        ; the entry before
        sta piece_no            ; from the first record
        ; read one record of the chain after another
.next_piece
        lda #<raw_record
        sta io_ptr
        lda #>raw_record
        sta io_ptr+1
        jsr rec_read            ; read it (from the REU, or the disk)
        lda raw_record+PIECE_FLAGS
        cmp #NEVER_WRITTEN
        beq .done               ; never written: the line ends here
        lda piece_no            ; note the record in the chain list
        asl
        adc #IMAGE_CHAIN        ; (the carry is clear: piece_no is small)
        tay
        lda rec_no
        sta (image_ptr),y
        iny
        lda rec_no+1
        sta (image_ptr),y
        lda piece_no
        bne .text               ; not the first record
        lda raw_record+PIECE_FLAGS ; the first: does a RETURN follow the line?
        and #PIECE_NO_RETURN
        beq .text               ; yes
        lda #LINE_NO_RETURN     ; no: the line's flag says so
        ldy #IMAGE_FLAGS
        sta (image_ptr),y
.text   lda raw_record+PIECE_FLAGS ; how many text bytes the record holds
        and #PIECE_LENGTH_BITS
        cmp #PIECE_TEXT+1
        bcc .length_ok          ; a possible number
        lda #PIECE_TEXT         ; (more cannot be: at most PIECE_TEXT)
.length_ok
        sta piece_len
        ldy #IMAGE_LEN          ; they go after the text so far
        lda (image_ptr),y
        sta image_pos
        clc
        adc piece_len
        sta (image_ptr),y       ; (the line's new length)
        lda image_pos
        clc
        adc #IMAGE_TEXT
        tay
        ldx #0
        ; copy the record's text into the image, byte by byte
.copy   cpx piece_len
        beq .copied             ; all of it
        lda raw_record+PIECE_DATA,x
        sta (image_ptr),y
        inx
        iny
        bne .copy               ; the next (always taken)
.copied inc piece_no
        lda piece_no
        cmp #MAX_PIECES
        beq .done               ; no line has more records
        lda raw_record+PIECE_NEXT ; the line's next record
        sta rec_no
        lda raw_record+PIECE_NEXT+1
        and #RECORD_NUMBER_BITS
        sta rec_no+1
        ora rec_no
        bne .next_piece         ; there is one: read it
.done   pla                     ; rec_no as it was
        sta rec_no+1
        pla
        sta rec_no
        rts

; Write the line image at image_ptr to the cache file as a chain of
; records: line_chain_assign, then line_chain_write. Returns with carry
; set, and a message, if the REL file is full (then nothing is written,
; and the chain list is as it was).
!zone write_line_chain
write_line_chain
        jsr line_chain_assign   ; the records it takes
        bcs .done               ; there are not enough
        jmp line_chain_write    ; write them (returning from there)
.done   rts

; piece_count = how many records the line image at image_ptr takes: its
; length / PIECE_TEXT, rounded up, and at least 1.
!zone count_pieces
count_pieces
        ldy #IMAGE_LEN
        lda (image_ptr),y
        ldx #0
        ; count the records, taking PIECE_TEXT away for each
.count  inx
        sec
        sbc #PIECE_TEXT
        beq .counted            ; it fills the last record exactly
        bcs .count              ; more text: another record
.counted
        stx piece_count
        rts

; Give the line image at image_ptr the records it takes, in its chain
; list. With A = 1 the records in the list are used again (more are
; taken, or the ones left over are given back); with A = 0 the line gets
; new records. Nothing is written yet. Then rec_no = its first record,
; and rec_multi = LINE_MULTI if it has more than one. Returns with carry
; set, and a message, if the REL file is full (then the chain list is as
; it was).
!zone line_chain_assign
line_chain_assign
        sta chain_reuse
        jsr count_pieces        ; how many it takes
        lda chain_reuse
        bne .give_back          ; the line keeps its records
        lda #0                  ; new records: the old chain list is not used
        ldy #IMAGE_CHAIN+2*MAX_PIECES-1
        ; clear it, from its end
.clear_chain
        sta (image_ptr),y
        dey
        cpy #IMAGE_CHAIN-1
        bne .clear_chain        ; the entry before
.give_back
        lda #MAX_PIECES-1       ; give back the records the line no longer
        sta piece_no            ; needs, from the end of its chain
        ; look at the chain list's entries from the last down to piece_count
.give_back_next
        lda piece_no
        cmp piece_count
        bcc .take               ; this one and those before it are needed
        jsr chain_list_entry    ; the record there
        lda rec_no
        ora rec_no+1
        beq .given_back         ; none
        jsr rec_free            ; give it back
        jsr .clear_entry        ; and take it out of the chain list
.given_back
        dec piece_no
        bpl .give_back_next     ; the entry before
.take   lda #0                  ; take records for the pieces that have none
        sta taken_pieces
        sta piece_no
        ; look at each piece the line needs
.take_next
        jsr chain_list_entry    ; has it a record?
        lda rec_no
        ora rec_no+1
        bne .has_record         ; yes
        jsr rec_alloc           ; no: take one
        bcc .got_record         ; got one
        jmp .full               ; there is none: the REL file is full
.got_record
        ldy piece_no            ; note that it was taken
        lda bit_masks,y
        ora taken_pieces
        sta taken_pieces
        jsr .set_entry          ; it goes into the chain list
.has_record
        inc piece_no
        lda piece_no
        cmp piece_count
        bne .take_next          ; more pieces
        jmp first_of_chain      ; rec_no and rec_multi (returning from there)
.full   lda #0                  ; give back the records taken here, from the
        sta piece_no            ; first piece on
        ; look at each piece: was its record taken here?
.untake ldy piece_no
        lda bit_masks,y
        and taken_pieces
        beq .untaken            ; no
        jsr chain_list_entry    ; yes: its record
        jsr rec_free            ; is given back,
        jsr .clear_entry        ; and taken out of the chain list
.untaken
        inc piece_no
        lda piece_no
        cmp #MAX_PIECES
        bne .untake             ; more pieces
        ldx #<m_rel_full
        ldy #>m_rel_full
        jsr message_set         ; "rel file full"
        sec                     ; report: not written
        rts
; The chain list's entry for piece piece_no = rec_no.
.set_entry
        lda piece_no
        asl
        adc #IMAGE_CHAIN        ; (the carry is clear: piece_no is small)
        tay
        lda rec_no
        sta (image_ptr),y
        iny
        lda rec_no+1
        sta (image_ptr),y
        rts
; The chain list's entry for piece piece_no = 0 (none).
.clear_entry
        lda piece_no
        asl
        adc #IMAGE_CHAIN        ; (the carry is clear: piece_no is small)
        tay
        lda #0
        sta (image_ptr),y
        iny
        sta (image_ptr),y
        rts

; rec_no = the line's first record (in the chain list of the line image
; at image_ptr), rec_multi = LINE_MULTI if it takes more than one record
; (piece_count). The carry is cleared.
first_of_chain
        lda #0
        sta piece_no
        jsr chain_list_entry    ; (the first record)
        lda #0
        ldx piece_count
        dex
        beq .single             ; one record
        lda #LINE_MULTI
.single sta rec_multi
        clc                     ; report: done
        rts

; Write the line image at image_ptr to the records in its chain list,
; one after another; a record past the end of the file on disk is
; checked (see check_new_record). Then rec_no = its first record, and
; rec_multi = LINE_MULTI if it has more than one.
!zone line_chain_write
line_chain_write
        jsr count_pieces        ; how many records
        lda #0                  ; write the records, the first first
        sta piece_no
        sta image_pos
        ; build and write one record after another
.write_next
        ldy #IMAGE_LEN          ; its text: what is left, at most PIECE_TEXT
        lda (image_ptr),y
        sec
        sbc image_pos
        cmp #PIECE_TEXT+1
        bcc .length_set         ; the rest fits
        lda #PIECE_TEXT         ; it does not: PIECE_TEXT of it
.length_set
        sta piece_len
        sta raw_record+PIECE_FLAGS
        lda piece_no
        beq .first_piece        ; the line's first record
        lda raw_record+PIECE_FLAGS ; a later one: it continues the line
        ora #PIECE_CONTINUED
        sta raw_record+PIECE_FLAGS
        jmp .links              ; on to the links
.first_piece
        ldy #IMAGE_FLAGS        ; does a RETURN follow the line?
        lda (image_ptr),y
        and #LINE_NO_RETURN
        beq .links              ; yes
        lda raw_record+PIECE_FLAGS ; no: the record says so
        ora #PIECE_NO_RETURN
        sta raw_record+PIECE_FLAGS
.links  lda #0                  ; the record before it (0: none)
        sta raw_record+PIECE_PREV
        sta raw_record+PIECE_PREV+1
        sta raw_record+PIECE_NEXT ; and after it (0: none)
        sta raw_record+PIECE_NEXT+1
        lda piece_no
        beq .no_prev            ; the first has none before it
        asl                     ; the entry before this one
        adc #IMAGE_CHAIN-2      ; (the carry is clear: piece_no is small)
        tay
        lda (image_ptr),y
        sta raw_record+PIECE_PREV
        iny
        lda (image_ptr),y
        sta raw_record+PIECE_PREV+1
.no_prev
        ldx piece_no
        inx
        cpx piece_count
        beq .no_next            ; the last has none after it
        txa                     ; the entry after this one
        asl
        adc #IMAGE_CHAIN        ; (the carry is clear: piece_no is small)
        tay
        lda (image_ptr),y
        sta raw_record+PIECE_NEXT
        iny
        lda (image_ptr),y
        sta raw_record+PIECE_NEXT+1
.no_next
        lda image_pos           ; the text, from image_pos on
        clc
        adc #IMAGE_TEXT
        tay
        ldx #0
        ; copy the text into the record, byte by byte
.copy   cpx piece_len
        beq .copied             ; all of it
        lda (image_ptr),y
        sta raw_record+PIECE_DATA,x
        inx
        iny
        bne .copy               ; the next (always taken)
.copied jsr chain_list_entry    ; the record's number
        lda #<raw_record
        sta io_ptr
        lda #>raw_record
        sta io_ptr+1
        lda piece_len           ; its size: the header and the text
        clc
        adc #PIECE_DATA
        sta write_len
        jsr rec_write           ; write it (to the REU, or the disk)
        lda quick_writes
        bne .written            ; (building the cache: checked every 32 lines)
        jsr check_new_record    ; a new record: did the drive extend the file?
.written
        lda image_pos           ; on to the next record's text
        clc
        adc #PIECE_TEXT
        sta image_pos
        inc piece_no
        lda piece_no
        cmp piece_count
        beq .all_written        ; that was the last record
        jmp .write_next         ; more records to write
.all_written
        jmp first_of_chain      ; rec_no and rec_multi (returning from there)

; rec_no = the entry for piece piece_no in the chain list of the line
; image at image_ptr.
chain_list_entry
        lda piece_no
        asl
        adc #IMAGE_CHAIN        ; (the carry is clear: piece_no is small)
        tay
        lda (image_ptr),y
        sta rec_no
        iny
        lda (image_ptr),y
        sta rec_no+1
        rts

; After record rec_no was written: if it lies past the end of the file
; on disk, ask the drive whether it managed (unless it went to the REU,
; which checks it when it reaches the disk); if it did, the file on disk
; now reaches past it. Returns with carry set, and a message, if it did
; not.
!zone check_new_record
check_new_record
        lda rec_no              ; is it past the end of the file on disk?
        cmp disk_high_water
        lda rec_no+1
        sbc disk_high_water+1
        bcc .fine               ; no: the write cannot fail for want of space
        jsr reu_routed          ; did it go to the REU?
        bcs .fine               ; yes: checked when it reaches the disk
        jsr check_rel_write     ; no: did the drive manage?
        bcs .done               ; no (the message is set)
        clc                     ; yes: the file on disk reaches past it now
        lda rec_no
        adc #1
        sta disk_high_water
        lda rec_no+1
        adc #0
        sta disk_high_water+1
.fine   clc                     ; report: written
.done   rts

; Give back every record of the line whose first record is rec_no
; (rec_multi: it has more than one). A line that takes one record needs
; no reading; for a longer one, the chain list comes from the cache, or
; else the chain is followed on the disk. rec_no is used up.
!zone free_line_records
free_line_records
        lda rec_no
        ora rec_no+1
        beq .done               ; no record: nothing to give back
        jsr cache_find          ; is the line in the cache?
        bcs .not_cached         ; no
        lda #0                  ; yes: its slot is free now (a waiting
        sta cache_tag_low,x     ; write is dropped: the records are free)
        sta cache_tag_high,x
        sta cache_dirty,x
        lda rec_multi
        beq .single             ; one record: give it back
        txa                     ; more: its chain list is in the slot
        clc
        adc cache_base
        sta image_ptr+1
        lda #0
        sta image_ptr
        sta piece_no
        ; give back each record in the chain list
.next_listed
        lda piece_no
        asl
        adc #IMAGE_CHAIN        ; (the carry is clear: piece_no is small)
        tay
        lda (image_ptr),y
        sta rec_no
        iny
        lda (image_ptr),y
        sta rec_no+1
        ora rec_no
        beq .done               ; the end of the list
        jsr rec_free            ; give it back
        inc piece_no
        lda piece_no
        cmp #MAX_PIECES
        bne .next_listed        ; the next
.done   rts                     ; (every way out of the routine ends here)
.not_cached
        lda rec_multi
        bne .follow_chain       ; more than one record: follow the chain
.single jmp rec_free            ; one record: give it back (returning from there)
.follow_chain
        lda #MAX_PIECES         ; (at most this many)
        sta piece_no
        ; read each record for the number of the next, and give it back
.next_on_disk
        lda #<raw_record
        sta io_ptr
        lda #>raw_record
        sta io_ptr+1
        jsr rec_read            ; read it (from the REU, or the disk)
        lda raw_record+PIECE_NEXT ; the next record
        sta chain_next
        lda raw_record+PIECE_NEXT+1
        and #RECORD_NUMBER_BITS
        sta chain_next+1
        lda raw_record+PIECE_FLAGS
        cmp #NEVER_WRITTEN
        beq .done               ; (never written: not part of a chain)
        jsr rec_free            ; give this one back
        lda chain_next
        sta rec_no
        lda chain_next+1
        sta rec_no+1
        ora rec_no
        beq .done               ; that was the last
        dec piece_no
        bne .next_on_disk       ; on to the next
        rts

;======================================================================
; the current line buffer (LINE_BUF holds line line_buf_line)
;======================================================================
; Load line line_no into LINE_BUF (the line held before is written back
; first if it changed).
!zone line_buf_load
line_buf_load
        lda line_no             ; keep the line number while line_buf_commit runs
        pha
        lda line_no+1
        pha
        jsr line_buf_commit     ; write back the line held now
        pla
        sta line_no+1
        sta line_buf_line+1
        pla
        sta line_no
        sta line_buf_line
        jsr get_line_rec        ; the line's first record
        lda rec_no
        ora rec_no+1
        beq .empty              ; none: an empty line
        jsr cache_get           ; find the line
        ldy #0
        ; copy its image into LINE_BUF, byte by byte
.copy   lda (rec_ptr),y
        sta LINE_BUF,y
        iny
        cpy #IMAGE_SIZE
        bne .copy               ; more bytes to copy
        beq .loaded             ; (always taken) done
.empty  lda #0                  ; no flags, length 0, no records
        sta LINE_BUF+IMAGE_FLAGS
        sta LINE_BUF+IMAGE_LEN
        ldy #2*MAX_PIECES-1
        ; clear the chain list, from its end
.clear_chain
        sta LINE_BUF+IMAGE_CHAIN,y
        dey
        bpl .clear_chain        ; the entry before
.loaded lda #1
        sta line_buf_valid
        lda #0
        sta line_buf_dirty
        rts

; Write LINE_BUF back if it changed. The line's records are used again,
; unless undo still needs them: then the line gets new ones (copy on
; write). A new line, which has no record yet, is always written.
!zone line_buf_commit
line_buf_commit
        lda line_buf_valid
        bne .holds_line         ; LINE_BUF holds a line
        rts                     ; it does not: nothing to do
.holds_line
        lda line_buf_line
        sta line_no
        lda line_buf_line+1
        sta line_no+1
        jsr get_line_rec        ; the line's first record
        lda line_buf_dirty
        bne .write_back         ; changed: write it
        lda rec_no
        ora rec_no+1
        bne .done               ; unchanged and has a record: nothing to do
.write_back
        lda rec_no              ; keep the old entry, to see if it changes
        sta old_entry
        lda rec_no+1
        ora rec_multi
        sta old_entry+1
        lda #0                  ; new records, unless the old ones may be used again
        sta chain_reuse
        lda rec_no
        ora rec_no+1
        beq .write              ; no record yet: new ones
        jsr rec_protected       ; does undo need the old records?
        bcs .write              ; yes: keep them, take new ones
        lda LINE_BUF+IMAGE_CHAIN ; is the chain list in LINE_BUF this line's?
        cmp rec_no
        bne .lost_chain         ; no
        lda LINE_BUF+IMAGE_CHAIN+1
        cmp rec_no+1
        bne .lost_chain         ; no
        inc chain_reuse         ; yes: use them again
        bne .write              ; (always taken)
.lost_chain
        jsr free_line_records   ; (should not happen) give the old records back
.write  lda #<LINE_BUF          ; write the line
        sta image_ptr
        lda #>LINE_BUF
        sta image_ptr+1
        lda chain_reuse
        jsr store_line          ; (written, or waiting in the cache)
        bcs .done               ; the REL file is full (the message is set)
        lda rec_no              ; has the entry changed?
        cmp old_entry
        bne .new_entry          ; yes
        lda rec_no+1
        ora rec_multi
        cmp old_entry+1
        beq .cache_it           ; no
.new_entry
        lda line_buf_line       ; yes: the index gets the new entry
        sta line_no
        lda line_buf_line+1
        sta line_no+1
        jsr set_line_rec        ; (set)
.cache_it
        lda #<LINE_BUF
        sta io_ptr
        lda #>LINE_BUF
        sta io_ptr+1
        jsr cache_line          ; the cache gets the new contents too
        lda #0
        sta line_buf_dirty
.done   rts

; Give the line image at image_ptr its records (A as for
; line_chain_assign) and write it: with an REU at once (into the REU),
; without one later, from the cache (see cache_line). Returns as
; line_chain_assign does.
!zone store_line
store_line
        ldx reu_on
        beq .later              ; no REU: written from the cache later
        jmp write_line_chain    ; into the REU now (returning from there)
.later  jmp line_chain_assign   ; its records only (returning from there)

; Put the line image at io_ptr into the cache, as the line whose first
; record is rec_no, after store_line: without an REU it waits there to
; be written.
cache_line
        lda reu_on
        beq .waits              ; no REU: it waits in the cache
        jmp cache_put           ; written already (returning from there)
.waits  jmp cache_put_dirty     ; (returning from there)

; Returns with carry set if record rec_no is the first record of a line
; held by the undo list (the old lines of the last change), so that line's
; records must not be overwritten.
!zone rec_protected
rec_protected
.undo_entry = screen_ptr        ; (shared pointer) the undo entry being compared
.left       = byte_count        ; (shared counter) entries still to compare
        lda undo_valid
        beq .not_protected      ; nothing to undo: nothing protected
        lda #<UNDO_LIST
        sta .undo_entry
        lda #>UNDO_LIST
        sta .undo_entry+1
        lda undo_old
        sta .left
        lda undo_old+1
        sta .left+1
        jsr hidden_ram_on       ; (the undo list is under the I/O chips)
        ; compare each entry of the undo list with rec_no
.next_entry
        lda .left
        ora .left+1
        beq .not_protected      ; all compared: not protected
        ldy #0
        lda (.undo_entry),y
        cmp rec_no
        bne .advance            ; a different record
        iny
        lda (.undo_entry),y
        and #RECORD_NUMBER_BITS ; (the record number's part)
        cmp rec_no+1
        beq .protected          ; this record: protected
.advance
        clc
        lda .undo_entry
        adc #ENTRY_SIZE
        sta .undo_entry
        bcc .count_down         ; no carry into the high byte
        inc .undo_entry+1
.count_down
        lda .left
        bne .low_byte_only      ; one less: only the low byte changes
        dec .left+1
.low_byte_only
        dec .left
        jmp .next_entry         ; compare the next one
.not_protected
        jsr hidden_ram_off      ; (the KERNAL and I/O back)
        clc                     ; report: not protected
        rts
.protected
        jsr hidden_ram_off      ; (the KERNAL and I/O back)
        sec                     ; report: protected
        rts

;======================================================================
; changes and undo
;
; A change replaces lines [undo_line, undo_line+undo_old) by
; [undo_line, undo_line+undo_new). The old index entries are kept in
; UNDO_LIST and their records are never overwritten while the undo is
; possible, so 'u' just swaps the entries back (and again for redo).
;======================================================================
; Begin a change of line_count lines at line line_no (both are kept): the
; line being edited is written back, the previous change can no longer
; be undone, and the old entries of these lines are kept for undo
; (unless there are more than UNDO_MAX of them).
!zone change_begin
change_begin
        lda line_no
        sta change_at
        lda line_no+1
        sta change_at+1
        lda line_count
        sta change_lines
        lda line_count+1
        sta change_lines+1
        jsr line_buf_commit     ; write back the line being edited
        jsr undo_commit         ; the previous change can no longer be undone
        jsr mark_change         ; the text is changing
        lda #1
        sta did_change
        lda #0
        sta undo_undone
        sta undo_valid
        lda #<UNDO_MAX
        cmp change_lines
        lda #>UNDO_MAX
        sbc change_lines+1
        bcc .too_big            ; more than UNDO_MAX lines: no undo
        lda change_at           ; keep the old entries for undo:
        sta undo_line
        sta line_no
        lda change_at+1
        sta undo_line+1
        sta line_no+1
        lda change_lines
        sta undo_old
        asl
        sta move_len
        lda change_lines+1
        sta undo_old+1
        rol
        sta move_len+1
        lda total_lines         ; and what the cursor and file were like
        sta undo_nlines
        lda total_lines+1
        sta undo_nlines+1
        lda cursor_line
        sta undo_curline
        lda cursor_line+1
        sta undo_curline+1
        lda cursor_col
        sta undo_curcol
        jsr index_entry_ptr     ; copy the entries to UNDO_LIST
        lda entry_ptr
        sta move_src
        lda entry_ptr+1
        sta move_src+1
        lda #<UNDO_LIST
        sta move_dst
        lda #>UNDO_LIST
        sta move_dst+1
        jsr hidden_ram_on       ; (the undo list is under the I/O chips)
        jsr move_fwd            ; copy them
        jsr hidden_ram_off      ; (the KERNAL and I/O back)
        lda #1
        sta undo_valid
.too_big
        lda change_at           ; give back line_no and line_count
        sta line_no
        lda change_at+1
        sta line_no+1
        lda change_lines
        sta line_count
        lda change_lines+1
        sta line_count+1
        rts

; Finish a change: write back the line being edited, and work out how
; many lines replaced the old ones (undo_new). If those are more than
; UNDO_MAX, the change cannot be undone after all.
!zone change_end
change_end
        jsr line_buf_commit     ; write back the line being edited
        lda undo_valid
        beq .done               ; no undo for this change
        clc                     ; undo_new = undo_old + total_lines - undo_nlines
        lda undo_old
        adc total_lines
        sta undo_new
        lda undo_old+1
        adc total_lines+1
        sta undo_new+1
        sec
        lda undo_new
        sbc undo_nlines
        sta undo_new
        lda undo_new+1
        sbc undo_nlines+1
        sta undo_new+1
        lda #<UNDO_MAX
        cmp undo_new
        lda #>UNDO_MAX
        sbc undo_new+1
        bcs .done               ; small enough to undo
        jsr undo_commit         ; too many lines: no undo
.done   rts

; Drop the undo information, giving back the records of the old lines
; that the text no longer uses.
!zone undo_commit
undo_commit
        lda undo_valid
        bne .drop               ; there is something to drop
        rts                     ; there is not
.drop   lda #0
        sta undo_valid
        lda #<UNDO_LIST
        sta undo_ptr
        lda #>UNDO_LIST
        sta undo_ptr+1
        lda undo_old
        sta undo_left
        lda undo_old+1
        sta undo_left+1
        ; look at each old entry: give its line's records back unless
        ; the new lines still use them
.next_entry
        lda undo_left
        ora undo_left+1
        beq .done               ; all entries looked at
        lda undo_ptr
        sta screen_ptr
        lda undo_ptr+1
        sta screen_ptr+1
        jsr hidden_ram_on       ; (the undo list is under the I/O chips)
        ldy #0
        lda (screen_ptr),y      ; the line's first record,
        sta rec_no
        iny
        lda (screen_ptr),y
        tax
        jsr hidden_ram_off      ; (the KERNAL and I/O back)
        txa
        and #RECORD_NUMBER_BITS
        sta rec_no+1
        txa                     ; and whether it has more
        and #LINE_MULTI
        sta rec_multi
        jsr in_new_range        ; do the new lines use this line?
        bcs .skip               ; yes: keep its records
        jsr free_line_records   ; no: give them back
.skip   clc
        lda undo_ptr
        adc #ENTRY_SIZE
        sta undo_ptr
        bcc .count_down         ; no carry into the high byte
        inc undo_ptr+1
.count_down
        lda undo_left
        bne .low_byte_only      ; one less: only the low byte changes
        dec undo_left+1
.low_byte_only
        dec undo_left
        jmp .next_entry         ; look at the next one
.done   rts

; Returns with carry set if record rec_no is the first record of one of
; the new lines [undo_line, undo_line+undo_new) (or is record 0, which is
; never given back).
!zone in_new_range
in_new_range
.left = byte_count              ; (shared counter) entries still to compare
        lda rec_no
        ora rec_no+1
        beq .used               ; record 0
        lda undo_line
        sta line_no
        lda undo_line+1
        sta line_no+1
        jsr index_entry_ptr     ; the first new line's entry
        lda undo_new
        sta .left
        lda undo_new+1
        sta .left+1
        ; compare each new line's record with rec_no
.next_entry
        lda .left
        ora .left+1
        beq .not_used           ; all compared: not used
        ldy #0
        lda (entry_ptr),y
        cmp rec_no
        bne .advance            ; a different record
        iny
        lda (entry_ptr),y
        and #RECORD_NUMBER_BITS ; (the record number's part)
        cmp rec_no+1
        beq .used               ; this record: used
.advance
        clc
        lda entry_ptr
        adc #ENTRY_SIZE
        sta entry_ptr
        bcc .count_down         ; no carry into the high byte
        inc entry_ptr+1
.count_down
        lda .left
        bne .low_byte_only      ; one less: only the low byte changes
        dec .left+1
.low_byte_only
        dec .left
        jmp .next_entry         ; compare the next one
.not_used
        clc                     ; report: not used
        rts
.used   sec                     ; report: used
        rts

; Undo (or redo) the last change: swap the lines in the text with the
; ones kept in UNDO_LIST. Returns with carry set if the file would have
; too many lines.
!zone undo_swap
undo_swap
.undo_entry = screen_ptr        ; (shared pointer) the undo entry being swapped
.new_total  = byte_count        ; the line count afterwards
        jsr line_buf_commit     ; write back the line being edited
        sec                     ; will the file grow? check the room
        lda undo_old
        sbc undo_new
        sta line_count
        lda undo_old+1
        sbc undo_new+1
        sta line_count+1
        bcc .room               ; it shrinks: there is room
        clc
        lda total_lines
        adc line_count
        sta .new_total
        lda total_lines+1
        adc line_count+1
        sta .new_total+1
        lda #<MAX_LINES
        cmp .new_total
        lda #>MAX_LINES
        sbc .new_total+1
        bcs .room               ; it fits
        rts                     ; report: no room (carry is set)
.room   lda #0                  ; LINE_BUF no longer holds a line
        sta line_buf_valid
        jsr mark_change         ; the text is changing
        lda undo_old            ; swap_count = the smaller of undo_old and
        sta swap_count          ; undo_new: those entries just swap places
        lda undo_old+1
        sta swap_count+1
        lda undo_new
        cmp undo_old
        lda undo_new+1
        sbc undo_old+1
        bcs .start_swap         ; undo_old is the smaller
        lda undo_new
        sta swap_count
        lda undo_new+1
        sta swap_count+1
.start_swap
        lda undo_line
        sta line_no
        lda undo_line+1
        sta line_no+1
        jsr index_entry_ptr     ; the first line's entry
        lda #<UNDO_LIST
        sta .undo_entry
        lda #>UNDO_LIST
        sta .undo_entry+1
        jsr hidden_ram_on       ; (the undo list is under the I/O chips)
        ; swap the entries one by one
.swap_next
        lda swap_count
        ora swap_count+1
        beq .swapped            ; all swapped
        ldy #0
        lda (entry_ptr),y
        tax
        lda (.undo_entry),y
        sta (entry_ptr),y
        txa
        sta (.undo_entry),y
        iny
        lda (entry_ptr),y
        tax
        lda (.undo_entry),y
        sta (entry_ptr),y
        txa
        sta (.undo_entry),y
        clc
        lda entry_ptr
        adc #ENTRY_SIZE
        sta entry_ptr
        bcc .next_undo          ; no carry into the high byte
        inc entry_ptr+1
.next_undo
        clc
        lda .undo_entry
        adc #ENTRY_SIZE
        sta .undo_entry
        bcc .count_down         ; no carry into the high byte
        inc .undo_entry+1
.count_down
        lda swap_count
        bne .low_byte_only      ; one less: only the low byte changes
        dec swap_count+1
.low_byte_only
        dec swap_count
        jmp .swap_next          ; swap the next one
.swapped
        jsr hidden_ram_off      ; (the KERNAL and I/O back)
        lda undo_old
        cmp undo_new
        bne .different          ; the counts differ: more to do
        lda undo_old+1
        cmp undo_new+1
        bne .different          ; the counts differ: more to do
        jmp .done               ; the same count: all swapped
.different
        lda undo_new
        cmp undo_old
        lda undo_new+1
        sbc undo_old+1
        bcs .shrink             ; more new lines than old: remove the surplus
        ; more old lines than new: insert undo_old - undo_new entries at
        ; undo_line + undo_new and fill them from UNDO_LIST
        clc
        lda undo_line
        adc undo_new
        sta line_no
        lda undo_line+1
        adc undo_new+1
        sta line_no+1
        sec
        lda undo_old
        sbc undo_new
        sta line_count
        lda undo_old+1
        sbc undo_new+1
        sta line_count+1
        jsr index_insert        ; open the room
        jsr index_entry_ptr     ; and copy the entries into it
        lda entry_ptr
        sta move_dst
        lda entry_ptr+1
        sta move_dst+1
        lda undo_new
        asl
        sta move_src
        lda undo_new+1
        rol
        sta move_src+1
        clc
        lda move_src
        adc #<UNDO_LIST
        sta move_src
        lda move_src+1
        adc #>UNDO_LIST
        sta move_src+1
        lda line_count
        asl
        sta move_len
        lda line_count+1
        rol
        sta move_len+1
        jsr hidden_ram_on       ; (the undo list is under the I/O chips)
        jsr move_fwd            ; copy them
        jsr hidden_ram_off      ; (the KERNAL and I/O back)
        jmp .done               ; all swapped
.shrink                         ; more new lines than old: move the surplus entries into UNDO_LIST,
        ; then take them out of the index
        clc
        lda undo_line
        adc undo_old
        sta line_no
        lda undo_line+1
        adc undo_old+1
        sta line_no+1
        sec
        lda undo_new
        sbc undo_old
        sta line_count
        lda undo_new+1
        sbc undo_old+1
        sta line_count+1
        jsr index_entry_ptr     ; the first surplus entry
        lda entry_ptr
        sta move_src
        lda entry_ptr+1
        sta move_src+1
        lda undo_old
        asl
        sta move_dst
        lda undo_old+1
        rol
        sta move_dst+1
        clc
        lda move_dst
        adc #<UNDO_LIST
        sta move_dst
        lda move_dst+1
        adc #>UNDO_LIST
        sta move_dst+1
        lda line_count
        asl
        sta move_len
        lda line_count+1
        rol
        sta move_len+1
        jsr hidden_ram_on       ; (the undo list is under the I/O chips)
        jsr move_fwd            ; copy them into UNDO_LIST
        jsr hidden_ram_off      ; (the KERNAL and I/O back)
        jsr index_delete        ; and take them out of the index
.done   lda undo_old            ; old and new swap roles (for redo)
        ldx undo_new
        sta undo_new
        stx undo_old
        lda undo_old+1
        ldx undo_new+1
        sta undo_new+1
        stx undo_old+1
        lda undo_line           ; mark the swapped entries' index records:
        sta line_no             ; [undo_line, + the smaller count)
        lda undo_line+1
        sta line_no+1
        lda undo_old
        sta line_count
        lda undo_old+1
        sta line_count+1
        lda undo_new
        cmp undo_old
        lda undo_new+1
        sbc undo_old+1
        bcs .mark               ; undo_old is the smaller
        lda undo_new
        sta line_count
        lda undo_new+1
        sta line_count+1
.mark   jsr mark_range_dirty    ; mark them
        clc                     ; report: done
        rts

; Something is about to change: note it.
!zone mark_change
mark_change
        lda #1
        sta modified
        sta need_sync
        lda #0
        sta sync_failed
        sta drain_failed
        rts                     ; (the header is marked not clean just before
                                ; the first record reaches the disk)

;======================================================================
; yank register (YANK_BUF, in the RAM under the KERNAL ROM)
;======================================================================
!zone yank
; Empty the yank register.
yank_reset
        lda #0
        sta yank_used
        sta yank_used+1
        sta yank_count
        sta yank_count+1
        sta yank_type
        rts

; Add the line record at rec_ptr to the yank register. Returns with
; carry set if it does not fit.
yank_rec
.size      = scratch3           ; the record's size: length + flags and length bytes
.new_used  = byte_count         ; the space used afterwards
.yank_dest = screen_ptr         ; (shared pointer) where it goes in YANK_BUF
        ldy #IMAGE_LEN
        lda (rec_ptr),y
        clc
        adc #IMAGE_TEXT
        sta .size
        clc
        lda yank_used
        adc .size
        sta .new_used
        lda yank_used+1
        adc #0
        sta .new_used+1
        lda #<YANK_BUF_SIZE
        cmp .new_used
        lda #>YANK_BUF_SIZE
        sbc .new_used+1
        bcc .too_big            ; it does not fit
        clc
        lda yank_used
        adc #<YANK_BUF
        sta .yank_dest
        lda yank_used+1
        adc #>YANK_BUF
        sta .yank_dest+1
        ldy #0
        ; copy the record byte by byte
.copy   lda (rec_ptr),y
        sta (.yank_dest),y
        iny
        cpy .size
        bne .copy               ; more bytes to copy
        lda .new_used
        sta yank_used
        lda .new_used+1
        sta yank_used+1
        inc yank_count
        bne .added              ; no carry into the high byte
        inc yank_count+1
.added  clc                     ; report: added
        rts
.too_big
        sec                     ; report: it does not fit
        rts

; Yank lines range_first to range_last (linewise). Returns with carry set
; if they do not fit (the register is then empty).
!zone yank_lines
yank_lines
        jsr yank_reset          ; start with an empty register
        lda range_first
        sta yank_line
        lda range_first+1
        sta yank_line+1
        ; add one line after another until range_last
.next_line
        lda range_last
        cmp yank_line
        lda range_last+1
        sbc yank_line+1
        bcc .all_yanked         ; past the last line
        lda yank_line
        sta line_no
        lda yank_line+1
        sta line_no+1
        jsr line_ptr_tmp        ; find the line (leaving the cache alone)
        jsr yank_rec            ; add it
        bcs .too_big            ; it did not fit
        inc yank_line
        bne .next_line          ; no carry: on to the next line
        inc yank_line+1
        jmp .next_line          ; on to the next line
.all_yanked
        lda #YANK_LINES
        sta yank_type
        clc                     ; report: yanked
        rts
.too_big
        jsr yank_reset          ; nothing is kept
        ldx #<m_yank_too_big
        ldy #>m_yank_too_big
        jsr message_set         ; say why
        sec                     ; report: too big
        rts

; Yank the characters char_start to char_end (not included) of the
; current line (characterwise).
!zone yank_chars
yank_chars
        jsr yank_reset          ; start with an empty register
        ldx char_start
        ldy #0
        ; copy the characters one by one
.copy   cpx char_end
        beq .copied             ; all copied
        lda LINE_BUF+IMAGE_TEXT,x
        sta YANK_BUF,y
        inx
        iny
        bne .copy               ; next character
.copied sty yank_count
        lda #YANK_CHARS
        sta yank_type
        rts
