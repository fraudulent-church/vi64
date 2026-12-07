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
; The REU block
;
; Assembled at the start of the record cache area (CACHE_AREA). With an
; REU this is the REU driver; without one, the main program never calls
; into it and its pages are given to the record cache as extra slots.
;
; How the REU is used (B banks of 64K; H = reu_half_banks = B/2):
;   read cache   banks 0 to H-1. One 256-byte slot per record, at a
;                fixed place: record r lives in bank (high byte of r,
;                masked to H-1), page (low byte of r). Bytes 0-253 hold
;                the record, 254 the epoch, 255 the high byte of r. The
;                epoch changes with every file opened, so the slots of
;                the last file no longer match.
;   write cache  banks H to B-1:
;     slots      all of them but the queue's area: H*256-64 slots of
;                256 bytes from bank H on; record r lives in slot
;                (r mod the number of slots). Bytes 0-253 hold the
;                record; 254-255 hold r while the record waits to be
;                written to the disk (0 when the slot is free).
;     queue      QUEUE_SIZE record numbers in the last 16K of the last
;                bank (pages QUEUE_FIRST_PAGE up), in the order the
;                records were written; the oldest are written to the
;                disk first.
;======================================================================
CACHE_AREA = (variables_end + 255) & $ff00 ; the record cache area, from the first page after the variables
CACHE_AREA_END = LINE_BUF       ; up to the line buffer
CACHE_AREA_SLOTS = (CACHE_AREA_END - CACHE_AREA) / 256 ; cache slots without an REU
QUEUE_SIZE = 8192               ; record numbers the queue holds (a power of two)
QUEUE_AREA_PAGES = 64           ; the queue's area: the last 16K of the last bank
QUEUE_FIRST_PAGE = 256-QUEUE_AREA_PAGES
SLOT_TAG   = RECORD_LEN         ; where a slot's tag is: after the record
TAG_LEN    = 2
REU_BANKS_MAX = 256             ; an REU has at most 256 banks (16 MB)
REU_NOT_READ = $ee              ; a fetch that did nothing leaves this in place

* = CACHE_AREA
reu_code_magic !pet "reu1"      ; the main program checks this to see that the REU code is here
REU_MAGIC_LEN = 4

;----------------------------------------------------------------------
; The jump table the main program calls through (only when reu_on).
reu_detect_via_table    jmp reu_detect ; how big is the REU?
reu_init_via_table      jmp reu_init ; set it up
drain_all_via_table     jmp drain_all ; everything to the disk
write_cache_discard_via_table jmp write_cache_discard ; forget the waiting records
reu_new_file_via_table  jmp reu_new_file ; forget the last file's records
reu_banner_via_table    jmp reu_banner ; the REU's size, for the start screen
reu_read_via_table      jmp reu_read ; read a record: from the REU, else the drive
reu_write_via_table     jmp reu_write ; write a record
reu_idle_via_table      jmp reu_idle ; disk work while no keys come
reu_header_via_table    jmp reu_header ; "reu n" for the header

;----------------------------------------------------------------------
; Move memory between the C64 and the REU: A = REU_STASH (C64 to REU)
; or REU_FETCH (REU to C64); dma_c64_address, dma_reu_address (3
; bytes: the third is the bank) and dma_length say what; dma_fixed =
; REU_FIX_C64_ADDRESS makes it a fill with one C64 byte. X is changed.
!zone reu_transfer
reu_transfer
        ldx dma_c64_address
        stx REU_C64_ADDRESS
        ldx dma_c64_address+1
        stx REU_C64_ADDRESS+1
        ldx dma_reu_address
        stx REU_EXPANSION_ADDRESS
        ldx dma_reu_address+1
        stx REU_EXPANSION_ADDRESS+1
        ldx dma_reu_address+2
        stx REU_EXPANSION_BANK
        ldx dma_length
        stx REU_LENGTH
        ldx dma_length+1
        stx REU_LENGTH+1
        ldx dma_fixed
        stx REU_ADDRESS_CONTROL
        sta REU_COMMAND         ; go (the transfer is done when this returns)
        rts

;----------------------------------------------------------------------
; Is there an REU, and how big? reu_half_banks = half its size in 64K
; banks (a power of two), or 0 if there is none, or it has under 128K.
!zone reu_detect
reu_detect
.half_banks = scratch4          ; half the banks found
.power      = scratch3          ; the largest power of two not above it, so far
        lda #0
        sta reu_half_banks
        ldx #REU_TEST_PATTERN   ; only an REU keeps what is written to its
        ldy #REU_TEST_PATTERN2  ; address registers:
        jsr .registers_keep     ; does it keep these?
        bne .done               ; no: no REU
        ldx #REU_TEST_PATTERN2
        ldy #REU_TEST_PATTERN
        jsr .registers_keep     ; and these?
        bne .done               ; no: no REU
        lda #0                  ; transfers of one byte: dma_byte, to and
        sta dma_fixed           ; from byte 0 of a bank
        sta dma_reu_address
        sta dma_reu_address+1
        sta dma_length+1
        lda #1
        sta dma_length
        lda #<dma_byte
        sta dma_c64_address
        lda #>dma_byte
        sta dma_c64_address+1
        ldy #REU_BANKS_MAX-1
        ; Write each bank's number into its byte 0, the highest bank first.
        ; Banks that are not there wrap round to banks that are, so the
        ; lower banks, written later, overwrite those numbers.
.write_bank_no
        sty dma_byte
        sty dma_reu_address+2
        lda #REU_STASH
        jsr reu_transfer        ; write the bank's number
        dey
        cpy #REU_BANKS_MAX-1
        bne .write_bank_no      ; on to the bank below (until bank 0 is done)
        ldy #0
        ; Read the numbers back from bank 0 up: the first bank that does not
        ; hold its own number is not there, and its number is the size.
.read_bank_no
        lda #REU_NOT_READ
        sta dma_byte
        sty dma_reu_address+2
        lda #REU_FETCH
        jsr reu_transfer        ; read the bank's byte 0
        cpy dma_byte
        bne .size_found         ; not its number: the REU has Y banks
        iny
        bne .read_bank_no       ; on to the next bank
        lda #REU_BANKS_MAX/2    ; all banks are there (16 MB): half of them
        bne .round_down         ; (always taken)
.size_found
        tya                     ; half the banks
        lsr
        beq .done               ; under 128K: not used
.round_down
        sta .half_banks         ; round down to a power of two
        lda #1
        ; double the power of two while it stays within half the banks
.double
        sta .power
        asl
        bcs .rounded            ; past 128: the last one is it
        cmp .half_banks
        beq .double             ; still within: try the next
        bcc .double             ; still within: try the next
.rounded
        lda .power
        sta reu_half_banks
.done   rts
; Write X and Y to the REU's C64 address register and read them back:
; the result is zero if both were kept.
.registers_keep
        stx REU_C64_ADDRESS
        sty REU_C64_ADDRESS+1
        cpx REU_C64_ADDRESS
        bne .kept_done          ; the first changed
        cpy REU_C64_ADDRESS+1   ; did the second?
.kept_done
        rts

;----------------------------------------------------------------------
; Set up the REU once its size is known: the masks and sizes, an empty
; queue, every slot free.
!zone reu_init
reu_init
        ldx reu_half_banks      ; the read cache's banks: masked by H-1
        dex
        stx read_bank_mask
        lda #<-QUEUE_AREA_PAGES ; write slots: H*256 less the queue's pages
        sta write_slots
        ldx reu_half_banks
        dex
        stx write_slots+1
        lda reu_half_banks      ; the queue: in the last bank, 2H-1
        asl
        sec
        sbc #1
        sta queue_bank
        lda #0                  ; the queue is empty, nothing waits
        sta queue_head
        sta queue_head+1
        sta queue_tail
        sta queue_tail+1
        sta queue_count
        sta queue_count+1
        sta header_dirty
        sta drain_failed
        sta slot_tag
        sta slot_tag+1
        lda write_slots         ; free every write slot
        sta queue_index
        lda write_slots+1
        sta queue_index+1
        lda reu_half_banks
        jsr zero_tags           ; (they start at bank H)
        jsr clear_read_tags     ; and every read slot
        lda #1                  ; the first epoch (0 is never one)
        sta read_cache_epoch
        rts

; Mark every read slot empty: H*256 slots from bank 0.
clear_read_tags
        lda #0
        sta queue_index
        lda reu_half_banks
        sta queue_index+1
        lda #0                  ; from bank 0 (going on into zero_tags)
; Zero the tags of queue_index slots, from page 0 of bank A on. The REU
; reloads its registers after each transfer (REU_STASH_AGAIN), so each
; slot needs only its page (and bank) changed: about 20 cycles a slot.
zero_tags
.slots_left = queue_index       ; (shared counter) slots still to do
        sta dma_reu_address+2
        lda #0
        sta slot_tag            ; the tag written: 0, 0
        sta slot_tag+1
        sta dma_reu_address+1   ; page 0,
        sta REU_EXPANSION_ADDRESS+1
        sta REU_LENGTH+1
        sta REU_ADDRESS_CONTROL
        lda #<slot_tag
        sta REU_C64_ADDRESS
        lda #>slot_tag
        sta REU_C64_ADDRESS+1
        lda #SLOT_TAG           ; byte SLOT_TAG,
        sta REU_EXPANSION_ADDRESS
        lda dma_reu_address+2   ; of bank A
        sta REU_EXPANSION_BANK
        lda #TAG_LEN
        sta REU_LENGTH
        ; zero one slot's tag after another
.next_slot
        lda #REU_STASH_AGAIN
        sta REU_COMMAND         ; zero this slot's tag
        inc dma_reu_address+1   ; on to the next page
        lda dma_reu_address+1
        sta REU_EXPANSION_ADDRESS+1
        bne .count              ; still in the same bank
        inc dma_reu_address+2   ; on to the next bank
        lda dma_reu_address+2
        sta REU_EXPANSION_BANK
.count  lda .slots_left         ; one slot fewer to do
        bne .count_low          ; no borrow from the high byte
        dec .slots_left+1
.count_low
        dec .slots_left
        lda .slots_left
        ora .slots_left+1
        bne .next_slot          ; more to do
        rts

; A new file: the read cache must not answer with the last file's
; records. A new epoch does that; when the epoch runs out (back to 0),
; every read slot is cleared and the epochs start again.
reu_new_file
        inc read_cache_epoch
        bne .done               ; a new epoch is enough
        jsr clear_read_tags     ; all epochs used: clear every read slot
        lda #1
        sta read_cache_epoch    ; and start again at 1
.done   rts

;----------------------------------------------------------------------
; Where things are in the REU: each sets dma_reu_address. A = the byte
; within the slot.
!zone reu_addresses
; The read slot of record rec_no.
read_slot_address
        sta dma_reu_address
        lda rec_no              ; page: the low byte of the record number
        sta dma_reu_address+1
        lda rec_no+1            ; bank: its high byte, within the read cache
        and read_bank_mask
        sta dma_reu_address+2
        rts
; The write slot of record rec_no: slot (rec_no mod write_slots), found
; by dividing, 16 steps of shift and subtract.
write_slot_address
        sta dma_reu_address
        lda #0
        sta slot_remainder
        sta slot_remainder+1
        lda rec_no
        sta slot_dividend
        lda rec_no+1
        sta slot_dividend+1
        ldx #16
        ; one step for each bit of the record number, the highest first
.divide_step
        asl slot_dividend       ; bring the next bit into the remainder
        rol slot_dividend+1
        rol slot_remainder
        rol slot_remainder+1
        lda slot_remainder      ; can write_slots be taken away?
        sec
        sbc write_slots
        tay
        lda slot_remainder+1
        sbc write_slots+1
        bcc .next_bit           ; no
        sta slot_remainder+1    ; yes: take it away
        sty slot_remainder
.next_bit
        dex
        bne .divide_step        ; on to the next bit
        lda slot_remainder      ; the slot: page and bank, from bank H on
        sta dma_reu_address+1
        lda slot_remainder+1
        clc
        adc reu_half_banks
        sta dma_reu_address+2
        rts
; Queue entry queue_index: 2 bytes each, from page QUEUE_FIRST_PAGE of
; the queue's bank on.
queue_entry_address
        lda queue_index
        asl
        sta dma_reu_address
        lda queue_index+1
        rol
        clc
        adc #QUEUE_FIRST_PAGE
        sta dma_reu_address+1
        lda queue_bank
        sta dma_reu_address+2
        rts

; Move the 2-byte tag between slot_tag and the REU at dma_reu_address.
; Read it:
fetch_tag
        lda #REU_FETCH
        bne .move_tag           ; (always taken)
; Write it:
stash_tag
        lda #REU_STASH
.move_tag
        pha                     ; (keeping the command)
        lda #<slot_tag
        sta dma_c64_address
        lda #>slot_tag
        sta dma_c64_address+1
        lda #TAG_LEN
        sta dma_length
        lda #0
        sta dma_length+1
        sta dma_fixed
        pla
        jmp reu_transfer        ; move it (returning from there)

; Read the record in the slot at dma_reu_address into memory at io_ptr
; (RECORD_LEN bytes).
fetch_record
        lda io_ptr
        sta dma_c64_address
        lda io_ptr+1
        sta dma_c64_address+1
        lda #RECORD_LEN
        sta dma_length
        lda #0
        sta dma_length+1
        sta dma_fixed
        lda #REU_FETCH
        jmp reu_transfer        ; read it (returning from there)

; Write write_len bytes from io_ptr into the slot at dma_reu_address
; (from its byte 0), and fill the rest of the record with 0s: the same
; record the drive would give back.
stash_record
        lda io_ptr
        sta dma_c64_address
        lda io_ptr+1
        sta dma_c64_address+1
        lda write_len
        sta dma_length
        lda #0
        sta dma_length+1
        sta dma_fixed
        lda #REU_STASH
        jsr reu_transfer        ; write the bytes
        lda write_len
        cmp #RECORD_LEN
        bcs .done               ; the whole record: no 0s needed
        sta dma_reu_address     ; the rest: from there,
        lda #<zero_byte
        sta dma_c64_address
        lda #>zero_byte
        sta dma_c64_address+1
        lda #RECORD_LEN         ; up to the end of the record,
        sec
        sbc write_len
        sta dma_length
        lda #REU_FIX_C64_ADDRESS ; all from the one 0 byte
        sta dma_fixed
        lda #REU_STASH
        jsr reu_transfer        ; fill it
        lda #0
        sta dma_fixed
.done   rts

;----------------------------------------------------------------------
; Read record rec_no into memory at io_ptr from the REU: the copy
; waiting in the write cache if there is one, else the read cache's.
; Returns with carry clear if found, set if the REU does not have it.
!zone reu_get
reu_get
        lda #SLOT_TAG           ; which record waits in its write slot?
        jsr write_slot_address  ; (where its tag is)
        jsr fetch_tag           ; (its tag says)
        lda slot_tag
        cmp rec_no
        bne .try_read_cache     ; another one (or none)
        lda slot_tag+1
        cmp rec_no+1
        bne .try_read_cache     ; another one
        lda #0                  ; this one: read it from there
        jsr write_slot_address  ; (where its record is)
        jmp .fetch              ; read it
.try_read_cache
        lda #SLOT_TAG           ; does its read slot hold it, for this file?
        jsr read_slot_address   ; (where its tag is)
        jsr fetch_tag           ; (its tag says)
        lda slot_tag
        cmp read_cache_epoch
        bne .not_found          ; no: from another file, or empty
        lda slot_tag+1
        cmp rec_no+1
        bne .not_found          ; no: another record
        lda #0                  ; yes: read it from there
        jsr read_slot_address   ; (where its record is)
.fetch  jsr fetch_record        ; read the record
        clc                     ; report: found
        rts
.not_found
        sec                     ; report: not in the REU
        rts

; Put record rec_no (write_len bytes at io_ptr) into the read cache.
!zone read_cache_put
read_cache_put
        lda #0
        jsr read_slot_address   ; its read slot
        jsr stash_record        ; the record
        lda read_cache_epoch    ; its tag: this file's epoch,
        sta slot_tag
        lda rec_no+1            ; and the record number's high byte
        sta slot_tag+1
        lda #SLOT_TAG
        jsr read_slot_address   ; (where the tag goes)
        jmp stash_tag           ; write the tag (returning from there)

;----------------------------------------------------------------------
; Write record rec_no (write_len bytes at io_ptr) into the write cache,
; where it waits for the disk. If another record waits in the same slot,
; that one is written to the disk first; if the disk refuses, this
; record is written straight to the disk instead.
!zone write_cache_put
write_cache_put
        lda #SLOT_TAG           ; what waits in its write slot?
        jsr write_slot_address  ; (where its tag is)
        jsr fetch_tag           ; (its tag says)
        lda slot_tag
        ora slot_tag+1
        beq .new                ; nothing: the slot is free
        lda slot_tag
        cmp rec_no
        bne .other_record       ; another record
        lda slot_tag+1
        cmp rec_no+1
        beq .stash              ; this one, still waiting: just replace it
.other_record
        jsr evict_slot          ; write the other record to the disk
        bcs .straight_to_disk   ; the disk refused it
.new    jsr queue_push          ; this record waits: add it to the queue
        bcs .straight_to_disk   ; no room in the queue
.stash  lda #0
        jsr write_slot_address  ; (where the record goes)
        jsr stash_record        ; the record into the slot
        lda rec_no              ; its tag: the record number
        sta slot_tag
        lda rec_no+1
        sta slot_tag+1
        lda #SLOT_TAG
        jsr write_slot_address  ; (where the tag goes)
        jsr stash_tag           ; write the tag
        jmp read_cache_put      ; and the read cache gets it too (returning from there)
.straight_to_disk
        jsr mark_header_unclean ; the header on disk must say "unclean" first
        jsr rel_write           ; write the record to the disk
        jmp read_cache_put      ; and the read cache gets it too (returning from there)

; Write the record waiting in rec_no's write slot (its number is in
; slot_tag) to the disk. rec_no, io_ptr and write_len are kept. Returns
; with carry set on a drive error.
evict_slot
        lda rec_no              ; keep rec_no, io_ptr and write_len
        pha
        lda rec_no+1
        pha
        lda io_ptr
        pha
        lda io_ptr+1
        pha
        lda write_len
        pha
        lda slot_tag            ; the record waiting there
        sta rec_no
        lda slot_tag+1
        sta rec_no+1
        jsr write_slot_to_disk  ; write it to the disk
        pla                     ; rec_no, io_ptr and write_len as they were
        sta write_len
        pla
        sta io_ptr+1
        pla
        sta io_ptr
        pla
        sta rec_no+1
        pla
        sta rec_no
        rts                     ; (with the carry from write_slot_to_disk)

; Before any record changes on the disk, the header there must say
; "unclean": a cut-off session is then noticed when the file is opened.
mark_header_unclean
        lda disk_clean
        beq .done               ; it says so already
        lda #0
        sta disk_clean
        lda io_ptr              ; keep io_ptr and write_len
        pha
        lda io_ptr+1
        pha
        lda write_len
        pha
        jsr write_header_unclean ; write the header, marked unclean
        pla                     ; io_ptr and write_len as they were
        sta write_len
        pla
        sta io_ptr+1
        pla
        sta io_ptr
.done   rts

; Write the record rec_no waiting in its write slot to the cache file
; on disk, and free the slot. Returns with carry set, and a message, on
; a drive error (the slot is then kept).
!zone write_slot_to_disk
write_slot_to_disk
        jsr mark_header_unclean ; the header on disk must say "unclean" first
        lda #<reu_record        ; the record into reu_record
        sta io_ptr
        lda #>reu_record
        sta io_ptr+1
        lda #0
        jsr write_slot_address  ; (where its record is)
        jsr fetch_record        ; read it from the slot
        ldy #RECORD_LEN-1
        ; look back from its end for the last byte that is not 0 (the
        ; drive fills the rest of a record with 0s)
.find_last
        lda reu_record,y
        bne .found              ; found it
        dey
        bne .find_last          ; look at the one before (the first is always written)
.found  iny                     ; the bytes up to and with it
        sty write_len
        jsr rel_write           ; write them
        lda rec_no              ; is the record past the end of the file on
        cmp disk_high_water     ; disk? Only then can the write fail
        lda rec_no+1            ; (the disk full): ask the drive
        sbc disk_high_water+1
        bcc .written            ; no: written
        jsr read_drive_status   ; did it work?
        bcs .error              ; no answer
        cmp #0
        beq .file_longer        ; 00: yes
        cmp #DOS_RECORD_NOT_PRESENT
        bne .error              ; not 50 (the file grew) either: no
.file_longer
        clc                     ; the file on disk now reaches past rec_no
        lda rec_no
        adc #1
        sta disk_high_water
        lda rec_no+1
        adc #0
        sta disk_high_water+1
.written
        lda #0                  ; the slot is free
        sta slot_tag
        sta slot_tag+1
        lda #SLOT_TAG
        jsr write_slot_address  ; (where the tag goes)
        jsr stash_tag           ; write its empty tag
        clc                     ; report: written
        rts
.error  jsr message_drive_status ; show the drive's message
        lda #1                  ; no more background writes until the next sync
        sta drain_failed
        sta io_error
        sec                     ; report: failed
        rts

;----------------------------------------------------------------------
; The queue of the record numbers that wait for the disk.
!zone queue
; Add rec_no to the queue. When the queue is full, the oldest waiting
; record is written to the disk first, until there is room. Returns
; with carry set if there is no room (the disk refused).
queue_push
        lda queue_count
        cmp #<QUEUE_SIZE
        lda queue_count+1
        sbc #>QUEUE_SIZE
        bcc queue_add           ; there is room: add it
        jsr drain_one_keeping   ; full: write the oldest out
        lda drain_failed
        beq queue_push          ; written: try again
        sec                     ; the disk refused: report no room
        rts
; drain_one, keeping rec_no, io_ptr and write_len.
drain_one_keeping
        lda rec_no              ; keep rec_no, io_ptr and write_len
        pha
        lda rec_no+1
        pha
        lda io_ptr
        pha
        lda io_ptr+1
        pha
        lda write_len
        pha
        jsr drain_one           ; write the oldest waiting record
        pla                     ; rec_no, io_ptr and write_len as they were
        sta write_len
        pla
        sta io_ptr+1
        pla
        sta io_ptr
        pla
        sta rec_no+1
        pla
        sta rec_no
        rts
; Add rec_no at the queue's tail (there is room). Returns with carry clear.
queue_add
        lda queue_tail
        sta queue_index
        lda queue_tail+1
        sta queue_index+1
        jsr queue_entry_address ; where the tail is
        lda #REU_STASH
        jsr queue_transfer      ; write rec_no there
        inc queue_tail          ; the tail moves on
        bne .tail_wrap          ; no carry into the high byte
        inc queue_tail+1
.tail_wrap
        lda queue_tail          ; and wraps round at the end of the queue
        and #<(QUEUE_SIZE-1)    ; (QUEUE_SIZE is a power of two)
        sta queue_tail
        lda queue_tail+1
        and #>(QUEUE_SIZE-1)
        sta queue_tail+1
        inc queue_count         ; one more waits
        bne .added              ; no carry into the high byte
        inc queue_count+1
.added  clc                     ; report: added
        rts
; Take the oldest entry from the queue's head into rec_no (the queue is
; not empty).
queue_pop
        lda queue_head
        sta queue_index
        lda queue_head+1
        sta queue_index+1
        jsr queue_entry_address ; where the head is
        lda #REU_FETCH
        jsr queue_transfer      ; read rec_no from there
        inc queue_head          ; the head moves on
        bne .head_wrap          ; no carry into the high byte
        inc queue_head+1
.head_wrap
        lda queue_head          ; and wraps round at the end of the queue
        and #<(QUEUE_SIZE-1)
        sta queue_head
        lda queue_head+1
        and #>(QUEUE_SIZE-1)
        sta queue_head+1
        lda queue_count         ; one fewer waits
        bne .count_low          ; no borrow from the high byte
        dec queue_count+1
.count_low
        dec queue_count
        rts
; Move rec_no to or from the queue entry at dma_reu_address: A =
; REU_STASH or REU_FETCH.
queue_transfer
        pha                     ; (keeping the command)
        lda #<rec_no
        sta dma_c64_address
        lda #>rec_no
        sta dma_c64_address+1
        lda #2
        sta dma_length
        lda #0
        sta dma_length+1
        sta dma_fixed
        pla
        jmp reu_transfer        ; move it (returning from there)

; Write the oldest waiting record to the disk. Queue entries whose slot
; holds another record by now are old: they are skipped. On a drive
; error the record goes back into the queue.
drain_one
        ; take entries from the queue until one is still waiting
.next_entry
        lda queue_count
        ora queue_count+1
        beq .done               ; the queue is empty
        jsr queue_pop           ; the oldest entry
        lda #SLOT_TAG           ; does its record still wait in its slot?
        jsr write_slot_address  ; (where its tag is)
        jsr fetch_tag           ; (its tag says)
        lda slot_tag
        cmp rec_no
        bne .next_entry         ; no: an old entry, skip it
        lda slot_tag+1
        cmp rec_no+1
        bne .next_entry         ; no: an old entry, skip it
        jsr write_slot_to_disk  ; yes: write it to the disk
        bcc .done               ; written
        jsr queue_add           ; the drive refused: it waits again
.done   rts

;----------------------------------------------------------------------
; One piece of background disk work: one waiting record, or, when none
; waits, the header (marked clean) once the memory is all synced.
; rec_no, io_ptr and write_len are kept. Returns with carry set if
; there was nothing to do.
!zone drain_step
drain_step
        lda rec_no              ; keep rec_no, io_ptr and write_len
        pha
        lda rec_no+1
        pha
        lda io_ptr
        pha
        lda io_ptr+1
        pha
        lda write_len
        pha
        lda queue_count
        ora queue_count+1
        beq .header             ; no records wait: the header?
        jsr drain_one           ; write the oldest waiting record
        clc                     ; report: work done
        bcc .return             ; (always taken)
.header lda header_dirty        ; does the header wait?
        beq .nothing            ; no: nothing to do
        lda need_sync
        bne .nothing            ; not yet: the memory has changes to sync first
        lda #1                  ; the cache on disk is clean now
        sta disk_clean
        jsr write_header        ; write the header
        jsr read_drive_status   ; did it work?
        bcs .error              ; no answer
        cmp #0
        beq .header_written     ; 00: yes
        cmp #DOS_RECORD_NOT_PRESENT
        bne .error              ; not 50 (a new record) either: no
.header_written
        lda #0
        sta header_dirty
        clc                     ; report: work done
        bcc .return             ; (always taken)
.error  jsr message_drive_status ; show the drive's message
        lda #1                  ; no more background writes until the next sync
        sta drain_failed
        sta io_error
        clc                     ; report: work done
        bcc .return             ; (always taken)
.nothing
        sec                     ; report: nothing to do
.return pla                     ; rec_no, io_ptr and write_len as they were
        sta write_len
        pla
        sta io_ptr+1
        pla
        sta io_ptr
        pla
        sta rec_no+1
        pla
        sta rec_no
        rts

; Bring the cache on disk fully up to date now: sync the memory into
; the write cache (the header last), then write everything waiting to
; the disk, showing how many records are left. Returns with carry set on
; an error.
!zone drain_all
drain_all
        lda #0
        sta drain_failed
        jsr sync                ; the memory into the write cache
        bcs .failed             ; that failed
        ; write out one waiting record after another, until none is left
.next_step
        lda drain_failed
        bne .failed             ; the drive refused
        ldx #<m_flushing
        ldy #>m_flushing
        jsr message_set         ; "writing to disk "
        clc                     ; the records left, and the header
        lda queue_count
        adc header_dirty
        sta number
        lda queue_count+1
        adc #0
        sta number+1
        jsr message_add_number  ; (how many)
        jsr message_show        ; show it now
        jsr drain_step          ; write one
        bcc .next_step          ; there was one: on to the next
        lda #0                  ; all written: clear the message
        sta message_len
        lda drain_failed
        bne .failed             ; the last one failed
        clc                     ; report: all on the disk
        rts
.failed sec                     ; report: failed
        rts

; Forget every waiting record (the cache file is being built again).
!zone write_cache_discard
write_cache_discard
        ; take the entries from the queue one by one, freeing their slots
.next_entry
        lda queue_count
        ora queue_count+1
        beq .empty              ; the queue is empty
        jsr queue_pop           ; the oldest entry
        lda #0                  ; its slot is free
        sta slot_tag
        sta slot_tag+1
        lda #SLOT_TAG
        jsr write_slot_address  ; (where the tag goes)
        jsr stash_tag           ; write the slot's empty tag
        jmp .next_entry         ; on to the next entry
.empty  lda #0                  ; no header waits, no failure
        sta header_dirty
        sta drain_failed
        rts

;----------------------------------------------------------------------
; The start screen's line: "reu 512k: 256k read + 256k write".
!zone reu_banner
reu_banner
        lda #0
        sta message_len         ; a new message
        ldx #<m_reu
        ldy #>m_reu
        jsr message_add         ; "reu "
        lda reu_half_banks      ; the size in K: H * 128,
        jsr .half_size          ; (H * 64)
        asl number              ; (doubled)
        rol number+1
        jsr message_add_number  ; shown
        ldx #<m_reu_k
        ldy #>m_reu_k
        jsr message_add         ; "k: "
        lda reu_half_banks      ; the read cache: H * 64 K
        jsr .half_size          ; (worked out)
        jsr message_add_number  ; shown
        ldx #<m_reu_read
        ldy #>m_reu_read
        jsr message_add         ; "k read + "
        lda reu_half_banks      ; the write cache: H * 64 K
        jsr .half_size          ; (worked out)
        jsr message_add_number  ; shown
        ldx #<m_reu_write
        ldy #>m_reu_write
        jmp message_add         ; "k write" (returning from there)
; number = A * 64: half the REU's size in K.
.half_size
        sta number
        lda #0
        sta number+1
        ldx #6
        ; double it six times
.double asl number
        rol number+1
        dex
        bne .double             ; double it again
        rts

;----------------------------------------------------------------------
; Record reads and writes for rec_read and rec_write in the main
; program.
!zone reu_read
; Read record rec_no: from the REU if it has it, else from the drive
; (and then into the read cache).
reu_read
        jsr reu_get             ; does the REU have it?
        bcc .done               ; yes: read
        jsr rel_read            ; no: from the drive
        lda write_len           ; (keeping write_len)
        pha
        lda #RECORD_LEN
        sta write_len
        jsr read_cache_put      ; the read cache gets all of it
        pla
        sta write_len
.done   rts

!zone reu_write
; Write record rec_no: into the write cache, or, while the cache is
; built (write_bypass), straight to the drive and into the read cache.
reu_write
        lda write_bypass
        bne .to_disk            ; the cache is being built: to the drive
        jmp write_cache_put     ; into the write cache (returning from there)
.to_disk
        jsr rel_write           ; to the drive
        lda rec_no              ; is it the header?
        cmp #<REC_POOL_FIRST
        lda rec_no+1
        sbc #>REC_POOL_FIRST
        bcc .done               ; yes: not kept (it is only read when a file is opened)
        jmp read_cache_put      ; no: into the read cache (returning from there)
.done   rts

; Called while the editor waits for a key: write one waiting record (or
; the header) to the disk.
!zone reu_idle
reu_idle
        lda drain_failed
        bne .done               ; the drive refused: wait for the next sync
        lda queue_count
        ora queue_count+1
        bne .work               ; records wait: write one
        lda header_dirty
        beq .done               ; nothing waits
        lda need_sync
        bne .done               ; the header waits until the memory is synced
.work   ldx #<drain_step
        ldy #>drain_step
        jmp idle_run            ; do one step, then redraw the header (returning from there)
.done   rts

; The header's "reu n  ": n is how many more records the write cache can
; take: its size (the write slots, at most the queue's size) less the
; records waiting for the disk (and the header). It goes down as lines
; change and back up as they reach the disk; the full number means that
; everything is on the disk.
!zone reu_header
reu_header
        ldx #<m_reu
        ldy #>m_reu
        jsr header_add_string   ; "reu "
        clc                     ; the records waiting, and the header
        lda queue_count
        adc header_dirty
        sta number
        lda queue_count+1
        adc #0
        sta number+1
        lda write_slots         ; the size: the write slots,
        ldx write_slots+1
        cpx #>QUEUE_SIZE
        bcc .size_known         ; fewer than the queue holds
        lda #<QUEUE_SIZE        ; or the queue's size
        ldx #>QUEUE_SIZE
.size_known
        sec                     ; the size less the waiting records
        sbc number
        sta number
        txa
        sbc number+1
        sta number+1
        bcs .show               ; (not below 0)
        lda #0
        sta number
        sta number+1
.show   jsr header_add_number   ; show it
        lda #PET_SPACE
        jsr header_add_char     ; and two spaces
        jmp header_add_char     ; (returning from there)

m_reu     !pet "reu ", 0
m_reu_k   !pet "k: ", 0
m_reu_read !pet "k read + ", 0
m_reu_write !pet "k write", 0
m_flushing !pet "writing to disk ", 0

reu_code_end
REU_CODE_PAGES = (reu_code_end - CACHE_AREA + 255) / 256 ; the pages the REU code takes
