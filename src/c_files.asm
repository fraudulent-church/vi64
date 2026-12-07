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
; Files: names, the drive channels, opening a file (loading its cache
; or building it from the SEQ file), bringing the cache on disk up to
; date (sync), writing the SEQ file (:w), and the free blocks count.
;
; File names:
;   file_prefix/file_prefix_len: the drive/partition/path part before
;                                the ':' (may be empty)
;   file_name/file_name_len:     the SEQ file's name (1 to 16 characters)
;   cache_name:                  the cache's name, file_name + ".vr"
;                                (long names: 10 characters, "~", two
;                                hex digits of a hash, ".vr")
;======================================================================
; Split the file spec at cmdline,X (up to the line's end) into
; typed_prefix and typed_name. Returns with carry set, and a message, if
; it is not a usable name.
!zone parse_file_spec
parse_file_spec
.start     = scratch3           ; where the spec starts (then where the name starts)
.end       = scratch4           ; where it ends
.colon_at  = scratch5           ; where its last ':' is
        lda #0
        sta typed_prefix_len
        sta typed_name_len
        stx .start
        ldy #NO_COLON           ; no ':' seen yet
        ; find the end of the spec, noting the last ':'
.find_end
        lda cmdline,x
        beq .end_found          ; the end of the line
        cmp #PET_COLON
        bne .next_char          ; not a ':'
        txa                     ; a ':': note where
        tay
.next_char
        inx
        bne .find_end           ; look at the next character
.end_found
        stx .end
        cpy #NO_COLON
        beq .no_prefix          ; no ':': no prefix
        sty .colon_at
        ldx .start
        ldy #0
        ; copy the prefix, up to the ':'
.copy_prefix
        cpx .colon_at
        beq .prefix_done        ; all of it copied
        cpy #PREFIX_MAX
        bcs .bad                ; too long
        lda cmdline,x
        sta typed_prefix,y
        iny
        inx
        bne .copy_prefix        ; next character
.prefix_done
        sty typed_prefix_len
        inx                     ; skip the ':'
        stx .start
.no_prefix
        ldx .start
        ldy #0
        ; copy the name, checking each character: , * ? = mean something
        ; to the drive, so a name cannot contain them
.copy_name
        cpx .end
        beq .name_done          ; all of it copied
        cpy #FILE_NAME_MAX
        bcs .bad                ; too long
        lda cmdline,x
        cmp #PET_COMMA
        beq .bad                ; a comma
        cmp #PET_STAR
        beq .bad                ; a star
        cmp #PET_QUESTION
        beq .bad                ; a question mark
        cmp #PET_EQUALS
        beq .bad                ; an equals sign
        sta typed_name,y
        iny
        inx
        bne .copy_name          ; next character
.name_done
        sty typed_name_len
        cpy #0
        beq .bad                ; no name at all
        clc                     ; report: a name
        rts
.bad    ldx #<m_bad_name
        ldy #>m_bad_name
        jsr message_set         ; say what a name may contain
        sec                     ; report: not a name
        rts

; Make the spec just parsed the current file's.
!zone use_typed_spec
use_typed_spec
        ldx #0
        ; copy the prefix, all PREFIX_MAX bytes
.copy_prefix
        lda typed_prefix,x
        sta file_prefix,x
        inx
        cpx #PREFIX_MAX
        bne .copy_prefix        ; more bytes to copy
        ldx #0
        ; copy the name, all FILE_NAME_MAX bytes
.copy_name
        lda typed_name,x
        sta file_name,x
        inx
        cpx #FILE_NAME_MAX
        bne .copy_name          ; more bytes to copy
        lda typed_prefix_len
        sta file_prefix_len
        lda typed_name_len
        sta file_name_len
        rts

; Keep a copy of the current file spec (to go back to it when :e fails).
!zone save_file_spec
save_file_spec
        ldx #PREFIX_MAX-1
        ; copy the prefix, last byte first
.copy_prefix
        lda file_prefix,x
        sta saved_prefix,x
        dex
        bpl .copy_prefix        ; more bytes to copy
        ldx #FILE_NAME_MAX-1
        ; copy the name, last byte first
.copy_name
        lda file_name,x
        sta saved_name,x
        dex
        bpl .copy_name          ; more bytes to copy
        lda file_prefix_len
        sta saved_prefix_len
        lda file_name_len
        sta saved_name_len
        rts

; Go back to the file spec kept by save_file_spec.
!zone restore_file_spec
restore_file_spec
        ldx #PREFIX_MAX-1
        ; copy the prefix back, last byte first
.copy_prefix
        lda saved_prefix,x
        sta file_prefix,x
        dex
        bpl .copy_prefix        ; more bytes to copy
        ldx #FILE_NAME_MAX-1
        ; copy the name back, last byte first
.copy_name
        lda saved_name,x
        sta file_name,x
        dex
        bpl .copy_name          ; more bytes to copy
        lda saved_prefix_len
        sta file_prefix_len
        lda saved_name_len
        sta file_name_len
        rts

; Make the cache's name from file_name: the name and ".vr"; for names of
; 14 characters or more, the first 10, "~", two hex digits of a hash of
; the whole name, and ".vr" (16 characters at most, as the drive allows).
!zone make_cache_name
make_cache_name
.hash = scratch3
        lda file_name_len
        cmp #CACHE_HASHED_LEN
        bcs .long_name          ; a long name: hashed
        ldx #0
        ; a short name: copy it whole, character by character
.copy_short
        cpx file_name_len
        beq .add_suffix         ; all copied: add ".vr"
        lda file_name,x
        sta cache_name,x
        inx
        bne .copy_short         ; next character
.long_name
        lda #0                  ; the hash of the whole name
        sta .hash
        ldx #0
        ; for each character: rotate the hash left and mix the character in
.hash_char
        lda .hash
        asl
        adc #0
        eor file_name,x
        sta .hash
        inx
        cpx file_name_len
        bne .hash_char          ; more characters to mix in
        ldx #0
        ; copy the first 10 characters, one by one
.copy_start
        lda file_name,x
        sta cache_name,x
        inx
        cpx #CACHE_HASH_KEEP
        bne .copy_start         ; more characters to copy
        lda #PET_TILDE          ; "~" (shown as the pi sign)
        sta cache_name,x
        inx
        lda .hash               ; the hash's first hex digit
        lsr
        lsr
        lsr
        lsr
        jsr hex_digit           ; as a character
        sta cache_name,x
        inx
        lda .hash               ; and its second
        and #%00001111
        jsr hex_digit           ; as a character
        sta cache_name,x
        inx
.add_suffix
        ldy #0
        ; add ".vr" character by character
.copy_suffix
        lda s_cache_suffix,y
        beq .done               ; all of it added
        sta cache_name,x
        inx
        iny
        bne .copy_suffix        ; next character
.done   stx cache_name_len
        rts
s_cache_suffix
        !pet ".vr", 0

; Turn A (0 to 15) into a hex digit character: 0 to 9, then A to F.
!zone hex_digit
hex_digit
        cmp #DIGITS_IN_BASE
        bcc .decimal            ; 0 to 9
        adc #KEY_A-DIGITS_IN_BASE-1 ; 10 to 15 become A to F (the carry adds the 1)
        rts
.decimal
        ora #PET_ZERO           ; 0 to 9 become "0" to "9"
        rts

;----------------------------------------------------------------------
; Building the name for OPEN (or a command) in name_buf, piece by piece.
!zone name_buf_zone
; Start a new name.
name_clear
        lda #0
        sta name_len
        rts
; Add the character in A.
name_add
        ldx name_len
        sta name_buf,x
        inc name_len
        rts
; Add the 0-terminated text at X/Y.
name_add_string
        stx text_ptr
        sty text_ptr+1
        ldy #0
        ; add one character after another up to the 0 that ends the text
.next_char
        lda (text_ptr),y
        beq .done               ; the end of the text
        jsr name_add            ; add the character
        iny
        bne .next_char          ; on to the next
.done   rts

!zone name_add_prefix
; Add "prefix:" if there is a prefix (nothing if there is none).
name_add_prefix
        ldy #0
        ; copy the prefix character by character
.next_char
        cpy file_prefix_len
        beq .copied             ; all of it copied
        lda file_prefix,y
        jsr name_add            ; add the character
        iny
        bne .next_char          ; on to the next
.copied lda file_prefix_len
        beq .done               ; there was no prefix: no ':' either
        lda #PET_COLON
        jmp name_add            ; the ':' (returning from there)
.done   rts
; Add "prefix:", or ":" alone when there is no prefix (after "@", "$" or
; "S" the drive wants a ':' before the name).
name_add_prefix_colon
        ldy #0
        ; copy the prefix character by character
.prefix_char
        cpy file_prefix_len
        beq .add_colon          ; all of it copied
        lda file_prefix,y
        jsr name_add            ; add the character
        iny
        bne .prefix_char        ; on to the next
.add_colon
        lda #PET_COLON
        jmp name_add            ; the ':' (returning from there)
; Add the file's name.
name_add_file_name
        ldy #0
        ; copy it character by character
.name_char
        cpy file_name_len
        beq .name_done          ; all of it copied
        lda file_name,y
        jsr name_add            ; add the character
        iny
        bne .name_char          ; on to the next
.name_done
        rts
; Add the cache's name.
name_add_cache_name
        ldy #0
        ; copy it character by character
.cache_char
        cpy cache_name_len
        beq .cache_done         ; all of it copied
        lda cache_name,y
        jsr name_add            ; add the character
        iny
        bne .cache_char         ; on to the next
.cache_done
        rts

; Send what is in name_buf to the drive as a command.
name_send_command
        ldx #0
        ; copy it into dos_command, byte by byte
.copy   cpx name_len
        beq .send               ; all of it copied
        lda name_buf,x
        sta dos_command,x
        inx
        bne .copy               ; next byte
.send   jmp send_command        ; send it (X = its length; returning from there)

;======================================================================
; channels; files_open notes which ones are open (OPEN_ bits)
;======================================================================
; Open the command channel of the drive, if it is not open yet.
; Returns with carry set, and a message, if there is no drive.
!zone open_command_channel
open_command_channel
        lda files_open
        and #OPEN_CMD
        bne .open               ; it is open already
        jsr name_clear          ; no name
        lda #LF_CMD
        jsr open_file           ; open it
        bcs .no_drive           ; the KERNAL refused
        lda files_open
        ora #OPEN_CMD
        sta files_open
        jsr read_drive_status   ; is a drive there?
        bcs .not_present        ; no answer
.open   clc                     ; report: open
        rts
.not_present
        lda #LF_CMD
        jsr KERNAL_CLOSE        ; ROM: close the channel again
        lda files_open
        and #255-OPEN_CMD
        sta files_open
.no_drive
        ldx #<m_no_device
        ldy #>m_no_device
        jsr message_set         ; "device not present"
        sec                     ; report: no drive
        rts

; Open the REL cache file, making it if it does not exist (with records
; of RECORD_LEN bytes). Returns with carry set, and a message, on an
; error (drive_error says which; an existing REL file with records of
; another length gives DOS_RECORD_NOT_PRESENT).
!zone open_rel
open_rel
        jsr name_clear          ; build prefix + cache name + ",l," + record length
        jsr name_add_prefix     ; where it is,
        jsr name_add_cache_name ; its name,
        ldx #<s_rel
        ldy #>s_rel
        jsr name_add_string     ; ",l,",
        lda #RECORD_LEN
        jsr name_add            ; and the record length
        lda #LF_REL
        jsr open_file           ; open it
        lda files_open          ; noted as open even on an error: the KERNAL
        ora #OPEN_REL           ; may keep it in its table (the carry from
        sta files_open          ; open_file is kept through this)
        bcs .kernal_error       ; the KERNAL refused
        jsr read_drive_status   ; what does the drive say?
        bcs .drive_error        ; nothing: no drive
        beq .opened             ; 00: open
.drive_error
        jsr message_drive_status ; show the drive's message
.failed jsr close_rel           ; close it again
        sec                     ; report: not open
        rts
.opened clc                     ; report: open
        rts
.kernal_error
        ldx #<m_io_error
        ldy #>m_io_error
        jsr message_set         ; "i/o error"
        lda #DOS_NO_DRIVE       ; (no status from the drive)
        sta drive_error
        jmp .failed             ; close it again, and report it

; Close the REL cache file, if it is open.
close_rel
        lda files_open
        and #OPEN_REL
        beq .rel_closed         ; it is not open
        lda #LF_REL
        jsr KERNAL_CLOSE        ; ROM: close it
        lda files_open
        and #255-OPEN_REL
        sta files_open
.rel_closed
        rts

; Close the SEQ file, if it is open.
close_seq
        lda files_open
        and #OPEN_SEQ
        beq .seq_closed         ; it is not open
        lda #LF_SEQ
        jsr KERNAL_CLOSE        ; ROM: close it
        lda files_open
        and #255-OPEN_SEQ
        sta files_open
.seq_closed
        rts

; Close every file, the command channel last.
close_all
        jsr KERNAL_CLRCHN       ; ROM: back to keyboard and screen
        jsr close_seq           ; the SEQ file
        jsr close_rel           ; the cache
        lda files_open
        and #OPEN_CMD
        beq .all_closed         ; the command channel is not open
        lda #LF_CMD
        jsr KERNAL_CLOSE        ; ROM: close it
        lda #0
        sta files_open
.all_closed
        rts

;======================================================================
; Opening a file: load its cache, or build the cache from the SEQ file.
;======================================================================
; Open the current file (file_prefix, file_name). Returns with carry set,
; and a message, if it cannot be opened.
!zone open_session
open_session
        lda reu_on
        beq .no_reu             ; no REU to clear
        jsr reu_new_file_via_table ; the REU forgets the last file's records
.no_reu lda #0
        sta have_file
        sta io_error
        jsr open_command_channel ; is there a drive?
        bcc .have_drive         ; yes
        rts                     ; no: give up (the message is set)
.have_drive
        jsr make_cache_name     ; the cache's name
        jsr open_rel            ; open the cache (made if there is none)
        bcc .cache_open         ; open
        lda drive_error         ; "record not present" on opening: its records
        cmp #DOS_RECORD_NOT_PRESENT ; are not RECORD_LEN bytes long, as those
        beq .foreign            ; of every vi64 cache are: not a vi64 cache
        rts                     ; another error: give up (the message is set)
.cache_open
        ldx #<m_opening
        ldy #>m_opening
        jsr message_now         ; "opening..." while the drive works
        lda #REC_HEADER         ; read the cache's header record
        sta rec_no
        lda #0
        sta rec_no+1
        lda #<raw_record
        sta io_ptr
        lda #>raw_record
        sta io_ptr+1
        jsr rel_read            ; read it
        jsr read_drive_status   ; was it there?
        cmp #DOS_RECORD_NOT_PRESENT
        beq .build              ; no: a new cache, build it
        lda raw_record
        cmp #NEVER_WRITTEN
        beq .build              ; never written: a new cache, build it
        ldx #MAGIC_LEN-1
        ; is it a vi64 cache? it must start with "vi64": compare byte by byte
.check_magic
        lda raw_record+HEADER_MAGIC,x
        cmp vi64_magic,x
        bne .foreign            ; not a vi64 cache: leave it alone
        dex
        bpl .check_magic        ; compare the next byte
        lda raw_record+HEADER_NAME_LEN ; is it this file's cache?
        cmp file_name_len
        bne .clash              ; no: the name it holds has another length
        tax
        beq .clash              ; no: it holds no name
        dex
        ; compare the name it holds with the file's, character by character
.check_name
        lda raw_record+HEADER_NAME,x
        cmp file_name,x
        bne .clash              ; another file's cache: leave it alone
        dex
        bpl .check_name         ; compare the next character
        lda raw_record+HEADER_VERSION ; made by this version of vi64?
        cmp #CACHE_VERSION
        bne .build              ; no: build it again
        jsr load_state          ; take the editor state from it
        bcs .build              ; it does not make sense: build it again
        jmp session_ready       ; loaded: get the editor ready (returning from there)
.build  jsr build_cache         ; build the cache from the SEQ file
        bcc session_ready       ; built: get the editor ready
        rts                     ; not possible: give up (the message is set)
.foreign
        lda #0                  ; '<cache> is not a vi64 cache'
        sta message_len
        jsr message_add_cache_name ; the cache's name
        ldx #<m_foreign
        ldy #>m_foreign
        jsr message_add         ; " is not a vi64 cache"
        jsr close_rel           ; leave the file alone
        sec                     ; report: not opened
        rts
.clash  lda #0                  ; '<cache> belongs to another file'
        sta message_len
        jsr message_add_cache_name ; the cache's name
        ldx #<m_clash
        ldy #>m_clash
        jsr message_add         ; " belongs to another file"
        jsr close_rel           ; leave the file alone
        sec                     ; report: not opened
        rts

; Get the editor ready for the file just loaded or built. Returns with
; carry clear.
session_ready
        jsr cache_init          ; no records in the memory cache yet
        lda #0                  ; nothing in LINE_BUF, nothing to undo,
        sta line_buf_valid      ; normal mode, no keys waiting
        sta line_buf_dirty
        sta undo_valid
        sta undo_undone
        sta mode
        sta redraw_cursor
        sta key_queue_len
        sta key_queue_pos
        lda #1
        sta have_file
        lda cursor_col
        sta want_col
        jsr fix_cursor_line     ; keep the cursor and the top line inside the file
        jsr show_file_info      ; '"name" 123 lines'
        lda disk_clean
        bne .clean              ; vi64 closed the cache properly last time
        ldx #<m_unclean
        ldy #>m_unclean
        jsr message_add         ; " [unclean cache]": it did not
.clean  lda #0
        sta redraw_from         ; draw the whole screen
        jsr read_free_blocks    ; how full the disk is, for the header
        clc                     ; report: opened
        rts

; Add the cache's name to the message.
!zone message_add_cache_name
message_add_cache_name
        ldy #0
        ; add it character by character
.next_char
        cpy cache_name_len
        beq .done               ; all of it added
        lda cache_name,y
        jsr message_add_char    ; add the character
        iny
        bne .next_char          ; on to the next
.done   rts

; Show '"name" 123 lines', with " [modified]" if the text has changes
; not yet written to the SEQ file.
!zone show_file_info
show_file_info
        lda #0
        sta message_len         ; a new message
        jsr message_add_file_name ; '"name"'
        lda #PET_SPACE
        jsr message_add_char    ; a space
        lda total_lines
        sta number
        lda total_lines+1
        sta number+1
        jsr message_add_number  ; the number of lines
        ldx #<m_lines
        ldy #>m_lines
        jsr message_add         ; " lines"
        lda modified
        beq .done               ; no changes to write
        ldx #<m_modified
        ldy #>m_modified
        jsr message_add         ; " [modified]"
.done   rts

; Keep the cursor's line and the top line inside the file (the cache
; may have kept them from a longer version of the file).
!zone fix_cursor_line
fix_cursor_line
        lda cursor_line         ; is the cursor past the last line?
        cmp total_lines
        lda cursor_line+1
        sbc total_lines+1
        bcc .cursor_ok          ; no
        lda #0                  ; yes: put it at the start of the file
        sta cursor_line
        sta cursor_line+1
        sta cursor_col
.cursor_ok
        lda top_line            ; is the top line past the last line?
        cmp total_lines
        lda top_line+1
        sbc total_lines+1
        bcc .top_ok             ; no
        lda cursor_line         ; yes: the screen starts at the cursor's line
        sta top_line
        lda cursor_line+1
        sta top_line+1
.top_ok rts

;----------------------------------------------------------------------
; Take the editor state from the header record in raw_record, then read
; the line index and the free record stack from the cache. Returns with
; carry set if the header does not make sense.
!zone load_state
load_state
        lda raw_record+HEADER_LINE_COUNT ; the number of lines:
        sta total_lines
        lda raw_record+HEADER_LINE_COUNT+1
        sta total_lines+1
        ora total_lines
        bne .has_lines          ; at least one, good
        jmp .bad                ; none: the header is wrong
.has_lines
        lda #<MAX_LINES         ; and no more than MAX_LINES
        cmp total_lines
        lda #>MAX_LINES
        sbc total_lines+1
        bcs .lines_ok           ; good
        jmp .bad                ; too many: the header is wrong
.lines_ok
        lda raw_record+HEADER_FREE_COUNT ; the free records:
        sta free_count
        lda raw_record+HEADER_FREE_COUNT+1
        sta free_count+1
        lda #<FREE_MAX          ; no more than the free stack holds
        cmp free_count
        lda #>FREE_MAX
        sbc free_count+1
        bcs .free_ok            ; good
        jmp .bad                ; too many: the header is wrong
.free_ok
        lda raw_record+HEADER_HIGH_WATER ; and the rest as it was saved
        sta high_water
        lda raw_record+HEADER_HIGH_WATER+1
        sta high_water+1
        lda raw_record+HEADER_CLEAN
        sta disk_clean
        lda raw_record+HEADER_MODIFIED
        sta modified
        lda raw_record+HEADER_CURSOR_LINE
        sta cursor_line
        lda raw_record+HEADER_CURSOR_LINE+1
        sta cursor_line+1
        lda raw_record+HEADER_CURSOR_COL
        sta cursor_col
        lda raw_record+HEADER_TOP_LINE
        sta top_line
        lda raw_record+HEADER_TOP_LINE+1
        sta top_line+1
        lda raw_record+HEADER_LEFT_COL
        sta left_col
        lda raw_record+HEADER_FREE_FIRST+1 ; (the free stack's first record, kept
        pha                     ; while the index is read)
        lda raw_record+HEADER_FREE_FIRST
        pha
        ldx #HEADER_END-1       ; the header as it is on disk, kept for
        ; marking it unclean later: copy it byte by byte
.keep_header
        lda raw_record,x
        sta header_rec,x
        dex
        bpl .keep_header        ; the byte before
        jsr chains_reset        ; no chain records known yet
        ; the line index: 2 bytes per line, from the first record of its chain on
        lda #<LINE_INDEX
        sta move_dst
        lda #>LINE_INDEX
        sta move_dst+1
        lda total_lines         ; 2 bytes per line
        asl
        sta byte_count
        lda total_lines+1
        rol
        sta byte_count+1
        jsr use_index_list      ; its records are listed in INDEX_CHAIN,
        lda #<INDEX_COUNTS      ; their counts in INDEX_COUNTS,
        sta count_ptr
        lda #>INDEX_COUNTS
        sta count_ptr+1
        lda #1
        sta chain_counts
        lda #<INDEX_LIST_MAX    ; at most INDEX_LIST_MAX of them
        sta chain_len
        lda #>INDEX_LIST_MAX
        sta chain_len+1
        lda raw_record+HEADER_INDEX_FIRST
        sta rec_no
        lda raw_record+HEADER_INDEX_FIRST+1
        sta rec_no+1
        jsr read_chain          ; read it
        pla                     ; (the free stack's first record back)
        sta rec_no
        pla
        sta rec_no+1
        bcs .bad                ; the chain is broken: the cache is wrong
        lda page_no             ; the records it has
        sta index_chain_len
        lda page_no+1
        sta index_chain_len+1
        ; the free record stack: 2 bytes per record, from the first record
        ; of its chain on
        lda #<FREE_STACK
        sta move_dst
        lda #>FREE_STACK
        sta move_dst+1
        lda free_count          ; 2 bytes per record
        asl
        sta byte_count
        lda free_count+1
        rol
        sta byte_count+1
        lda #<FREE_CHAIN_LIST   ; its records are listed in FREE_CHAIN,
        sta chain_list
        lda #>FREE_CHAIN_LIST
        sta chain_list+1
        lda #<FREE_RECS         ; at most FREE_RECS of them
        sta chain_len
        lda #>FREE_RECS
        sta chain_len+1
        lda #0                  ; (no counts kept)
        sta chain_counts
        jsr read_chain          ; read it
        bcs .bad                ; the chain is broken: the cache is wrong
        lda page_no             ; the records it has
        sta free_chain_len
        lda page_no+1
        sta free_chain_len+1
        jsr clear_dirty         ; the index in memory matches the disk
        lda high_water          ; the records up to high_water exist on disk
        sta disk_high_water
        lda high_water+1
        sta disk_high_water+1
        lda #0
        sta need_sync           ; nothing to save yet
        clc                     ; report: loaded
        rts
.bad    sec                     ; report: the header is wrong
        rts

; Read a chain of records of entries saved by sync, from its first
; record rec_no on: each record's entries (as many as its flags say) go
; to memory at move_dst, one record's after another's, and the chain's
; records go into the list at chain_list; for the index (chain_counts
; set) each record's count goes into INDEX_COUNTS too. page_no = the
; records in the chain, which may have no more than chain_len. Returns
; with carry set if the chain is broken: holding more or fewer than
; byte_count bytes of entries, too long, or with a record that does not
; hold entries.
!zone read_chain
read_chain
.take = scratch3                ; how many bytes this record gives
        lda #0                  ; no records yet
        sta page_no
        sta page_no+1
        jmp .next_record        ; to the first
.broken sec                     ; report: broken
        rts
        ; one record after another, until the chain ends
.next_record
        lda rec_no
        ora rec_no+1
        bne .one_more           ; there is a record after the last
        jmp .chain_ended        ; none: the chain ends
.one_more
        lda page_no             ; is there room for one more?
        cmp chain_len
        lda page_no+1
        sbc chain_len+1
        bcs .broken             ; no: the chain is too long
        jsr chain_append        ; it goes into the list
        lda #<raw_record
        sta io_ptr
        lda #>raw_record
        sta io_ptr+1
        jsr rel_read            ; read it
        lda raw_record+PIECE_FLAGS
        and #255-COUNT_BITS
        cmp #PIECE_TABLE
        bne .broken             ; it does not hold entries
        lda raw_record+PIECE_FLAGS ; how many it holds
        and #COUNT_BITS
        cmp #RECORD_ENTRIES+1
        bcs .broken             ; more than a record can
        tax                     ; (kept)
        asl                     ; its bytes
        sta .take
        lda byte_count+1
        bne .fits               ; many bytes still to come
        lda byte_count
        cmp .take
        bcc .broken             ; fewer than it holds: the chain is wrong
.fits   jsr hidden_ram_on       ; (the free stack and counts are under the I/O chips)
        lda chain_counts
        beq .entries            ; not the index: no counts
        txa                     ; the record's count
        ldy #0
        sta (count_ptr),y
        inc count_ptr           ; (the next one's place)
        bne .entries            ; no carry into the high byte
        inc count_ptr+1
.entries
        ldy #0
        ; copy them byte by byte
.copy   cpy .take
        beq .copied             ; all of them
        lda raw_record+PIECE_DATA,y
        sta (move_dst),y
        iny
        bne .copy               ; the next (always taken)
.copied jsr hidden_ram_off      ; (the KERNAL and I/O back)
        clc                     ; the next go after them
        lda move_dst
        adc .take
        sta move_dst
        bcc .moved_on           ; no carry into the high byte
        inc move_dst+1
.moved_on
        sec                     ; that many fewer bytes to read
        lda byte_count
        sbc .take
        sta byte_count
        lda byte_count+1
        sbc #0
        sta byte_count+1
        lda raw_record+PIECE_NEXT ; on to the record after it
        sta rec_no
        lda raw_record+PIECE_NEXT+1
        sta rec_no+1
        inc page_no             ; one more record
        bne .to_next            ; no carry into the high byte
        inc page_no+1
.to_next
        jmp .next_record        ; on to it
.chain_ended
        lda byte_count
        ora byte_count+1
        beq .complete           ; all entries are in
        jmp .broken             ; entries are missing: the chain is too short
.complete
        clc                     ; report: read
        rts

;----------------------------------------------------------------------
; Build the cache again from the SEQ file. Returns with carry set, and
; a message, if that fails.
!zone build_cache
build_cache
        lda #1                  ; with an REU, the new cache's records go
        sta write_bypass        ; straight to the disk, not through the REU;
        sta quick_writes        ; the drive is asked every 32 lines, not after each record
        jsr build_cache_inner   ; build it
        php                     ; (keeping the result)
        lda #0
        sta write_bypass
        sta quick_writes
        lda high_water          ; the records up to high_water are on disk now
        sta disk_high_water
        lda high_water+1
        sta disk_high_water+1
        plp
        rts
build_cache_inner
        lda reu_on
        beq .no_reu             ; no REU to clear
        jsr reu_new_file_via_table ; the REU forgets the last file's records
.no_reu ldx #<m_building
        ldy #>m_building
        jsr message_now         ; "building cache..." while the drive works
        jsr close_rel           ; close the cache, to delete it and make it again
        jsr name_clear          ; a new command:
        lda #DOS_SCRATCH
        jsr name_add            ; "S" (delete),
        jsr name_add_prefix_colon ; "prefix:" (or ":"),
        jsr name_add_cache_name ; and the cache's name
        jsr name_send_command   ; delete it
        jsr read_drive_status   ; (whatever the drive says: it may not have existed)
        jsr open_rel            ; make it again
        bcc .cache_open         ; made
        rts                     ; not possible: give up (the message is set)
.cache_open
        lda #0                  ; no lines yet, the cursor at the start,
        sta total_lines         ; nothing modified, nothing to undo
        sta total_lines+1
        sta free_count
        sta free_count+1
        sta cursor_line
        sta cursor_line+1
        sta cursor_col
        sta top_line
        sta top_line+1
        sta left_col
        sta modified
        sta line_buf_valid
        sta undo_valid
        sta disk_clean          ; (no header to mark unclean: it comes last)
        lda #<REC_POOL_FIRST    ; all records after the header are free
        sta high_water
        sta disk_high_water     ; (none of them is on the disk yet)
        lda #>REC_POOL_FIRST
        sta high_water+1
        sta disk_high_water+1
        jsr chains_reset        ; the index and the free stack have no records yet
        jsr clear_dirty         ; nothing of the index to save yet
        ; open the SEQ file, to read it
        jsr name_clear          ; its name for OPEN:
        jsr name_add_prefix     ; "prefix:" (if there is one),
        jsr name_add_file_name  ; the file's name,
        ldx #<s_seq_read
        ldy #>s_seq_read
        jsr name_add_string     ; and ",s,r" (a SEQ file, to read)
        lda #LF_SEQ
        jsr open_file           ; open it
        bcs .kernal_error       ; the KERNAL refused
        lda files_open
        ora #OPEN_SEQ
        sta files_open
        jsr read_drive_status   ; what does the drive say?
        bcs .drive_error        ; nothing: no drive
        cmp #DOS_FILE_NOT_FOUND
        beq .new_file           ; no such file yet: a new file
        cmp #0
        bne .drive_error        ; another error
        jsr import_seq          ; read the file's lines into the cache
        php                     ; (keeping the result)
        jsr close_seq           ; close the SEQ file
        plp
        bcs .fail               ; that failed (the message is set)
        lda total_lines
        ora total_lines+1
        bne .lines_in           ; it had lines
        beq .empty              ; an empty file (always taken)
.new_file
        jsr close_seq           ; close the SEQ file
.empty  lda #1                  ; it gets one empty line,
        sta total_lines
        lda #0
        sta total_lines+1
        lda #0                  ; with no record yet (record 0)
        sta rec_no
        sta rec_no+1
        sta rec_multi
        sta line_no
        sta line_no+1
        jsr set_line_rec        ; line 0 has record 0
.lines_in
        jsr index_pack          ; the whole index is to be saved, packed,
        lda #0                  ; and the header
        sta disk_clean
        jsr sync                ; save them
        lda io_error
        bne .fail               ; the disk is full, or failed
        clc                     ; report: built
        rts
.drive_error
        jsr message_drive_status ; show the drive's message
        jsr close_seq           ; close the SEQ file
.fail   jsr close_rel           ; (every failure ends here) close the cache
        sec                     ; report: not built
        rts
.kernal_error
        ldx #<m_io_error
        ldy #>m_io_error
        jsr message_set         ; "i/o error"
        jmp .fail               ; close the cache and report the failure

; Read the SEQ file, line by line, into new records of the cache. A line
; ends at a RETURN; a line longer than LINE_MAX goes on in the next line
; (its record is marked as having no RETURN after it). Returns with carry
; set, and a message, if the file is too large or the disk fails.
!zone import_seq
import_seq
.byte   = scratch3              ; the byte just read
.status = scratch4              ; IO_STATUS after reading it
        lda #0
        sta have_pending
        sta pending_ended_file
        sta import_done
        ; one line after another, until the whole file is in
.next_line
        lda import_done
        beq .read_line          ; more to read
        jmp .done               ; all read: finish
.read_line
        ldy #0                  ; nothing in the line yet
        lda have_pending
        beq .no_pending         ; no byte left over from a long line
        lda pending_byte        ; the left-over byte starts this line
        sta LINE_BUF+IMAGE_TEXT
        ldy #1
        lda #0
        sta have_pending
        lda pending_ended_file
        beq .no_pending         ; more of the file follows it: read on
        sty import_len          ; it was the file's last byte: the line is
        lda #LINE_NO_RETURN     ; that byte alone, with no RETURN after it
        sta import_flags
        lda #1
        sta import_done
        jmp .store_line         ; store it
.no_pending
        sty import_len
        ldx #LF_SEQ
        jsr KERNAL_CHKIN        ; ROM: read from the SEQ file
        lda #0
        sta IO_STATUS
        ; read bytes until the line ends
.read_byte
        jsr KERNAL_CHRIN        ; ROM: the next byte
        sta .byte
        lda IO_STATUS
        sta .status
        and #IO_ERRORS
        bne .no_byte            ; a timeout, or no drive: no byte came
        lda .byte
        cmp #PET_RETURN
        beq .return             ; the end of the line
        ldy import_len
        cpy #LINE_MAX
        bcs .full               ; the line is full
        sta LINE_BUF+IMAGE_TEXT,y ; add the byte to the line
        inc import_len
        lda .status
        and #IO_END_OF_FILE
        bne .last_line          ; it was the file's last byte
        jmp .read_byte          ; read on
.return lda #0                  ; a line with a RETURN after it
        sta import_flags
        lda .status
        and #IO_END_OF_FILE
        beq .store_line         ; more of the file follows: store this line
        lda #1                  ; the RETURN was the file's last byte
        sta import_done
        bne .store_line         ; store this line (always taken)
.full   lda .byte               ; the byte is kept for the next line
        sta pending_byte
        lda #1
        sta have_pending
        lda #LINE_NO_RETURN     ; this line goes on in the next one
        sta import_flags
        lda .status
        and #IO_END_OF_FILE
        beq .store_line         ; more of the file follows: store this line
        lda #1                  ; the kept byte was the file's last
        sta pending_ended_file
        bne .store_line         ; store this line (always taken)
        ; the file ends without a RETURN after its last line
.last_line
        lda #LINE_NO_RETURN     ; the line has no RETURN after it,
        sta import_flags
        lda #1
        sta import_done
        bne .store_line         ; store it (always taken)
.no_byte
        lda #1                  ; the file ends here
        sta import_done
        lda import_len
        bne .last_line          ; store the line read so far, with no RETURN
        jsr KERNAL_CLRCHN       ; ROM: back to the keyboard
        jmp .done               ; nothing more to store: finish
.store_line
        jsr KERNAL_CLRCHN       ; ROM: back to the keyboard
        lda import_flags        ; the record: the flags,
        sta LINE_BUF+IMAGE_FLAGS
        lda import_len          ; the length (the text is in place)
        sta LINE_BUF+IMAGE_LEN
        lda total_lines         ; is there room for another line?
        cmp #<MAX_LINES
        lda total_lines+1
        sbc #>MAX_LINES
        bcs .too_big            ; no: the file is too large
        lda #<LINE_BUF          ; write the line
        sta image_ptr
        lda #>LINE_BUF
        sta image_ptr+1
        lda #0
        jsr write_line_chain    ; as a chain of new records
        bcs .fail               ; the REL file is full (the message is set)
        lda total_lines         ; the new last line
        sta line_no
        lda total_lines+1
        sta line_no+1
        jsr set_line_rec        ; starts in the chain's first record
        inc total_lines         ; one line more
        bne .counted            ; no carry into the high byte
        inc total_lines+1
.counted
        lda total_lines
        and #%00011111
        bne .line_done          ; every 32 lines:
        jsr check_rel_write     ; is the disk full?
        lda io_error
        bne .fail               ; it is full, or failed: stop
        jsr show_progress       ; show how far we are
.line_done
        jmp .next_line          ; on to the next line
.done   jsr check_rel_write     ; did the last writes work?
        lda io_error
        bne .fail               ; no: report the failure
        clc                     ; report: all read
        rts
.too_big
        ldx #<m_too_big
        ldy #>m_too_big
        jsr message_set         ; "file too large"
.fail   sec                     ; report: failed
        rts

; Show "reading 1234": the lines read so far.
!zone show_progress
show_progress
        ldx #<m_reading
        ldy #>m_reading
        jsr message_set         ; "reading "
        lda total_lines
        sta number
        lda total_lines+1
        sta number+1
        jsr message_add_number  ; the count
        jmp message_show        ; show it now (returning from there)

;======================================================================
; Saving: bring the cache on disk up to date (sync), and write the SEQ
; file (:w).
;======================================================================
; Bring the cache on disk up to date with memory: the line being edited,
; the lines waiting in the cache, the index records that changed, the
; changed part of the free record stack, and the header (marked clean).
; Returns with carry set, and a message, on a drive error. With
; sync_may_stop set (in the background) it stops when a key is waiting,
; with the carry clear and need_sync still set; the next sync goes on
; from there.
!zone sync
sync    jsr line_buf_commit     ; the line being edited goes to its records first
        jsr write_dirty_slots   ; then the lines waiting in the cache
        bcc .lines_written      ; all written
        cmp #0
        bne .lines_failed       ; the drive refused one
        jmp .stopped            ; a key is waiting: stop for now
.lines_failed
        jmp .failed             ; (the message is set)
.lines_written
        jsr size_chains         ; the index and the free stack get the records they need
        bcc .chains_sized       ; they have them
        jmp .failed             ; the REL file is full (the message is set)
.chains_sized
        lda #<LINE_INDEX        ; the index, from the first record of its chain on
        sta entries_ptr
        lda #>LINE_INDEX
        sta entries_ptr+1
        jsr use_index_list      ; (the index's chain)
        lda index_chain_len
        sta chain_len
        lda index_chain_len+1
        sta chain_len+1
        lda #<INDEX_COUNTS
        sta count_ptr
        lda #>INDEX_COUNTS
        sta count_ptr+1
        lda #0
        sta page_no
        sta page_no+1
        ; go through the index's records, writing the ones marked to be
        ; written (each is marked clean once it is)
.next_index_rec
        jsr .chain_end          ; past its last record?
        beq .free_stack         ; yes: on to the free stack
        jsr hidden_ram_on       ; (the counts are under the I/O chips)
        ldy #0
        lda (count_ptr),y       ; its count
        tax
        jsr hidden_ram_off      ; (the KERNAL and I/O back)
        txa
        and #COUNT_BITS
        sta page_entries        ; (the lines it holds)
        txa
        bpl .skip_index_rec     ; not marked: leave it
        jsr .key_stops          ; a key waiting in the background?
        bcc .write_index        ; no
        jmp .stopped            ; yes: stop for now
.write_index
        jsr write_page          ; write it
        bcc .index_written      ; written
        jmp .failed             ; the drive could not (the message is set)
.index_written
        jsr hidden_ram_on       ; (the counts are under the I/O chips)
        ldy #0
        lda (count_ptr),y       ; it is clean now
        and #COUNT_BITS
        sta (count_ptr),y
        jsr hidden_ram_off      ; (the KERNAL and I/O back)
.skip_index_rec
        inc count_ptr           ; the next one's count
        bne .next_entries       ; (no carry into the high byte)
        inc count_ptr+1
.next_entries
        jsr next_page           ; on to the next record
        jmp .next_index_rec     ; and see to it
.free_stack
        lda free_dirty
        and free_dirty+1
        cmp #NOTHING_MOVED
        bne .free_changed       ; it changed
        jmp .header             ; it did not: on to the header
.free_changed
        lda free_dirty          ; the lowest changed entry
        sta entry_number
        lda free_dirty+1
        sta entry_number+1
        jsr index_rec_of_entry  ; which of its records holds it?
        jsr .note_first_moved   ; (noted)
        lda #<FREE_STACK        ; the free stack, from the first record of its chain on
        sta entries_ptr
        lda #>FREE_STACK
        sta entries_ptr+1
        lda #<FREE_CHAIN_LIST
        sta chain_list
        lda #>FREE_CHAIN_LIST
        sta chain_list+1
        lda free_chain_len
        sta chain_len
        lda free_chain_len+1
        sta chain_len+1
        lda free_count          ; the entries for its records
        sta chain_left
        lda free_count+1
        sta chain_left+1
        lda #0
        sta page_no
        sta page_no+1
        ; go through the free stack's records, writing the ones from the
        ; one with the lowest change on
.next_free_rec
        jsr .chain_end          ; past its last record?
        beq .header             ; yes: on to the header
        lda #RECORD_ENTRIES     ; it holds RECORD_ENTRIES of them,
        ldx chain_left+1
        bne .free_entries_set   ; (many left)
        cmp chain_left
        bcc .free_entries_set   ; (more than that left)
        lda chain_left          ; or what is left
.free_entries_set
        sta page_entries
        sec                     ; (fewer left for the ones after it)
        lda chain_left
        sbc page_entries
        sta chain_left
        lda chain_left+1
        sbc #0
        sta chain_left+1
        lda page_no             ; below the lowest change?
        cmp first_moved_rec
        lda page_no+1
        sbc first_moved_rec+1
        bcc .skip_free_rec      ; yes: leave it
        jsr .key_stops          ; a key waiting in the background?
        bcs .stopped            ; yes: stop for now
        jsr write_page          ; write it
        bcs .failed             ; the drive could not (the message is set)
.skip_free_rec
        jsr next_page           ; on to the next record
        jmp .next_free_rec      ; and see to it
.header jsr reu_routed          ; do record writes go to the REU first?
        bcc .write_header       ; no: write the header now
        lda #1                  ; yes: the header is written once the REU's
        sta header_dirty        ; writes have reached the disk
        jmp .saved              ; done for now
.write_header
        lda #1                  ; the cache on disk is clean now
        sta disk_clean
        jsr write_header        ; write the header record
        jsr read_drive_status   ; did it work?
        bcs .error              ; no answer
        cmp #0
        beq .saved              ; 00: yes
        cmp #DOS_RECORD_NOT_PRESENT
        beq .saved              ; 50, a new record: yes
.error  jsr message_drive_status ; show the drive's message
.failed lda #1
        sta io_error
        sec                     ; report: failed
        rts
.saved  jsr clear_dirty         ; nothing of the free stack left to save
        lda #0
        sta need_sync
.stopped
        clc                     ; report: saved (or stopped, need_sync still set)
        rts
; Should sync stop for a waiting key? (Carry set if it should.)
.key_stops
        lda sync_may_stop
        beq .go_on              ; it may not stop
        lda KEYS_WAITING
        beq .go_on              ; no key
        sec                     ; report: stop
        rts
.go_on  clc                     ; report: go on
        rts
; first_moved_rec = dirty_rec.
.note_first_moved
        lda dirty_rec
        sta first_moved_rec
        lda dirty_rec+1
        sta first_moved_rec+1
        rts
; Is page_no past the chain's last record? (The result is zero if it is,
; for a branch.)
.chain_end
        lda page_no
        cmp chain_len
        bne .not_at_end         ; no
        lda page_no+1
        cmp chain_len+1
.not_at_end
        rts

; Give the index's chain a record for each list entry that has none yet
; (index_holes), and the free stack's chain as many records as it
; needs: one for every RECORD_ENTRIES entries. The free stack's records
; it no longer needs are given back to the free stack; as that can make
; it need one more, its chain keeps a record that it would need again
; then. When the free stack's chain changes, all of it is written again
; (a link changed). Returns with carry set, and a message, if the REL
; file is full.
!zone size_chains
size_chains
        lda index_holes
        beq .free_chain         ; every index record has its number
        jsr use_index_list      ; the index's chain
        lda #0                  ; from its first record
        sta page_no
        sta page_no+1
        ; look at each record's number, taking one where it has none
.next_hole
        lda page_no             ; past the last?
        cmp index_chain_len
        lda page_no+1
        sbc index_chain_len+1
        bcs .holes_filled       ; yes: all have a number
        jsr chain_get           ; its number
        lda rec_no
        ora rec_no+1
        bne .has_number         ; it has one
        jsr rec_alloc           ; none: take a record
        bcs .full               ; there is none
        jsr chain_entry_ptr     ; it goes into the list
        ldy #ENTRY_THIS
        lda rec_no
        sta (chain_ptr),y
        iny
        lda rec_no+1
        sta (chain_ptr),y
.has_number
        inc page_no             ; on to the next
        bne .next_hole          ; (no carry into the high byte)
        inc page_no+1
        jmp .next_hole          ; (with the carry)
.holes_filled
        lda #0                  ; no holes left
        sta index_holes
.free_chain
        lda #<FREE_CHAIN_LIST   ; the free stack's chain
        sta chain_list
        lda #>FREE_CHAIN_LIST
        sta chain_list+1
        ; give back its last record while the records before it would
        ; hold the free stack with that record on it too
.trim_free
        lda #RECORD_ENTRIES     ; (free_count + 1 + RECORD_ENTRIES - 1)
        jsr .free_need          ; / RECORD_ENTRIES records would hold that
        lda dirty_rec           ; has it more?
        cmp free_chain_len
        lda dirty_rec+1
        sbc free_chain_len+1
        bcs .grow_free          ; no
        ldx #CHAIN_FREE         ; yes:
        jsr chain_shorten       ; one record fewer
        jsr .mark_free          ; (write all of it: a link changed)
        jmp .trim_free          ; and see again
        ; add records until it has as many as the free stack needs (a
        ; record taken from the free stack makes it need fewer)
.grow_free
        lda #RECORD_ENTRIES-1   ; (free_count + RECORD_ENTRIES - 1)
        jsr .free_need          ; / RECORD_ENTRIES records hold the free stack
        lda free_chain_len      ; has it as many?
        cmp dirty_rec
        lda free_chain_len+1
        sbc dirty_rec+1
        bcs .sized              ; yes: done
        ldx #CHAIN_FREE         ; no:
        jsr chain_lengthen      ; one record more
        bcs .full               ; there is none
        jsr .mark_free          ; (write all of it: a link changed)
        jmp .grow_free          ; and see again
.sized  clc                     ; report: sized
        rts
.full   ldx #<m_rel_full
        ldy #>m_rel_full
        jsr message_set         ; "rel file full"
        sec                     ; report: not possible
        rts
; dirty_rec = (free_count + A) / RECORD_ENTRIES.
.free_need
        clc
        adc free_count
        sta entry_number
        lda free_count+1
        adc #0
        sta entry_number+1
        jmp index_rec_of_entry  ; (returning from there)
; The whole free stack is to be written, from its first entry on.
.mark_free
        lda #0
        sta free_dirty
        sta free_dirty+1
        rts

; Write record page_no of the chain at chain_list: PIECE_TABLE and its
; count (page_entries), the links to the records before and after it in
; the chain, and the page_entries entries at entries_ptr, up to the
; last byte that is not 0 (the drive fills the rest of a record with
; 0s). Returns with carry set, and a message, if the record makes the
; file on disk longer and the drive could not write it (the disk is
; full).
!zone write_page
write_page
        lda page_entries        ; a record of entries, and how many
        ora #PIECE_TABLE
        sta raw_record+PIECE_FLAGS
        jsr chain_entry_ptr     ; its entry in the chain's list
        jsr hidden_ram_on       ; (the list is in the RAM under the KERNAL)
        ldy #ENTRY_BEFORE       ; the record before it,
        lda (chain_ptr),y
        sta raw_record+PIECE_PREV
        iny
        lda (chain_ptr),y
        sta raw_record+PIECE_PREV+1
        ldy #ENTRY_THIS         ; the record itself,
        lda (chain_ptr),y
        sta rec_no
        iny
        lda (chain_ptr),y
        sta rec_no+1
        ldy #ENTRY_AFTER        ; and the record after it
        lda (chain_ptr),y
        sta raw_record+PIECE_NEXT
        iny
        lda (chain_ptr),y
        sta raw_record+PIECE_NEXT+1
        lda page_entries        ; its entries' bytes
        asl
        sta page_bytes
        ldy #0
        ; copy the entries (the free stack's are under the I/O chips),
        ; then 0s to the end of the record
.copy   cpy page_bytes
        beq .copied             ; all of them
        lda (entries_ptr),y
        sta raw_record+PIECE_DATA,y
        iny
        bne .copy               ; the next (always taken)
.copied lda #0
        ; clear the rest, byte by byte
.clear  cpy #PIECE_TEXT
        beq .cleared            ; up to the end
        sta raw_record+PIECE_DATA,y
        iny
        bne .clear              ; the next (always taken)
.cleared
        jsr hidden_ram_off      ; (the KERNAL and I/O back)
        ldy #RECORD_LEN-1
        ; look back from the end for the last byte that is not 0
.find_last
        lda raw_record,y
        bne .found              ; found it
        dey
        bne .find_last          ; look at the one before (the flags are never 0)
.found  iny                     ; the bytes up to and with it
        sty write_len
        lda #<raw_record
        sta io_ptr
        lda #>raw_record
        sta io_ptr+1
        jsr rec_write           ; write them (to the REU, or the drive)
        jmp check_new_record    ; did the drive manage? (returning from there)

; Move on to the chain's next record: entries_ptr past this one's
; page_entries entries, page_no by one.
!zone next_page
next_page
        lda page_entries        ; their bytes
        asl
        clc
        adc entries_ptr
        sta entries_ptr
        bcc .moved_on           ; no carry into the high byte
        inc entries_ptr+1
.moved_on
        inc page_no
        bne .done               ; no carry into the high byte
        inc page_no+1
.done   rts

; Write the header record: the editor state, marked clean or not as
; disk_clean says. rec_no is kept.
!zone write_header
write_header
        ldx #MAGIC_LEN-1
        ; "vi64" first, byte by byte
.copy_magic
        lda vi64_magic,x
        sta header_rec+HEADER_MAGIC,x
        dex
        bpl .copy_magic         ; the next byte
        lda #CACHE_VERSION      ; the layout of the cache
        sta header_rec+HEADER_VERSION
        jsr hidden_ram_on       ; (the chains' lists are in the RAM under the KERNAL)
        lda INDEX_CHAIN         ; the first records of the chains (0: none)
        sta header_rec+HEADER_INDEX_FIRST
        lda INDEX_CHAIN+1
        sta header_rec+HEADER_INDEX_FIRST+1
        lda FREE_CHAIN
        sta header_rec+HEADER_FREE_FIRST
        lda FREE_CHAIN+1
        sta header_rec+HEADER_FREE_FIRST+1
        jsr hidden_ram_off      ; (the KERNAL and I/O back)
        lda total_lines         ; the text's size and records
        sta header_rec+HEADER_LINE_COUNT
        lda total_lines+1
        sta header_rec+HEADER_LINE_COUNT+1
        lda high_water
        sta header_rec+HEADER_HIGH_WATER
        lda high_water+1
        sta header_rec+HEADER_HIGH_WATER+1
        lda free_count
        sta header_rec+HEADER_FREE_COUNT
        lda free_count+1
        sta header_rec+HEADER_FREE_COUNT+1
        lda disk_clean          ; its state
        sta header_rec+HEADER_CLEAN
        lda modified
        sta header_rec+HEADER_MODIFIED
        lda cursor_line         ; where the cursor and the screen were
        sta header_rec+HEADER_CURSOR_LINE
        lda cursor_line+1
        sta header_rec+HEADER_CURSOR_LINE+1
        lda cursor_col
        sta header_rec+HEADER_CURSOR_COL
        lda top_line
        sta header_rec+HEADER_TOP_LINE
        lda top_line+1
        sta header_rec+HEADER_TOP_LINE+1
        lda left_col
        sta header_rec+HEADER_LEFT_COL
        lda file_name_len       ; and whose cache it is: the file's name
        sta header_rec+HEADER_NAME_LEN
        ldx #FILE_NAME_MAX-1
        ; copy all of the name's bytes, the last first
.copy_name
        lda file_name,x
        sta header_rec+HEADER_NAME,x
        dex
        bpl .copy_name          ; the next byte
        jmp write_header_rec    ; write it (returning from there)

; Mark the cache on disk as not clean: the header last written (or
; read) is written again, with HEADER_CLEAN 0 and HEADER_MODIFIED from
; modified. Its other fields stay as the last sync left them, matching
; the chains of the index and the free stack on the disk. rec_no is kept.
write_header_unclean
        lda #0
        sta header_rec+HEADER_CLEAN
        lda modified
        sta header_rec+HEADER_MODIFIED
; Write header_rec to the header record, straight to the disk. rec_no is
; kept.
write_header_rec
        lda rec_no              ; keep rec_no
        pha
        lda rec_no+1
        pha
        lda #<header_rec        ; HEADER_END bytes to record REC_HEADER
        sta io_ptr
        lda #>header_rec
        sta io_ptr+1
        lda #HEADER_END
        sta write_len
        lda #REC_HEADER
        sta rec_no
        lda #0
        sta rec_no+1
        jsr rel_write           ; write them, straight to the disk
        pla                     ; rec_no as it was
        sta rec_no+1
        pla
        sta rec_no
        rts

;----------------------------------------------------------------------
; Write the text to a SEQ file; name_buf holds its name for OPEN
; ("@prefix:name,s,w"). Returns with carry set, and a message, on a
; failure.
!zone write_seq
write_seq
.line_len   = scratch5          ; the length of the line being written
.line_flags = scratch6          ; and its flags
        jsr line_buf_commit     ; the line being edited goes to its record first
        ldx #<m_writing
        ldy #>m_writing
        jsr message_now         ; "writing..." while the drive works
        lda #LF_SEQ
        jsr open_file           ; open the SEQ file
        bcc .opened             ; the KERNAL opened it
        jmp .kernal_error       ; the KERNAL refused
.opened lda files_open
        ora #OPEN_SEQ
        sta files_open
        jsr read_drive_status   ; what does the drive say?
        bcs .open_failed        ; nothing: no drive
        beq .write_lines        ; 00: open
.open_failed
        jsr message_drive_status ; show the drive's message
        jsr close_seq           ; close the SEQ file
        sec                     ; report: not written
        rts
.write_lines
        lda #0                  ; from the first line, no bytes written yet
        sta file_line
        sta file_line+1
        sta written_bytes
        sta written_bytes+1
        sta written_bytes+2
        ; write the lines one by one
.next_line
        lda file_line
        cmp total_lines
        lda file_line+1
        sbc total_lines+1
        bcs .all_written        ; past the last line: all written
        lda file_line
        sta line_no
        lda file_line+1
        sta line_no+1
        jsr line_ptr_tmp        ; find the line's record
        clc                     ; entry_ptr: its text
        lda rec_ptr
        adc #IMAGE_TEXT
        sta entry_ptr
        lda rec_ptr+1
        adc #0
        sta entry_ptr+1
        ldy #IMAGE_LEN
        lda (rec_ptr),y
        sta .line_len
        ldy #IMAGE_FLAGS
        lda (rec_ptr),y
        sta .line_flags
        ldx #LF_SEQ
        jsr KERNAL_CHKOUT       ; ROM: write to the SEQ file
        ldy #0
        ; write the text byte by byte
.next_byte
        cpy .line_len
        beq .text_written       ; all of it written
        lda (entry_ptr),y
        jsr KERNAL_CHROUT       ; ROM: write the byte
        iny
        bne .next_byte          ; on to the next
.text_written
        tya                     ; count the bytes written
        clc
        adc written_bytes
        sta written_bytes
        bcc .text_counted       ; no carry into the middle byte
        inc written_bytes+1
        bne .text_counted       ; no carry into the top byte
        inc written_bytes+2
.text_counted
        lda .line_flags
        and #LINE_NO_RETURN
        bne .line_done          ; no RETURN after this line
        lda #PET_RETURN
        jsr KERNAL_CHROUT       ; ROM: write the RETURN
        inc written_bytes       ; and count it
        bne .line_done          ; no carry into the middle byte
        inc written_bytes+1
        bne .line_done          ; no carry into the top byte
        inc written_bytes+2
.line_done
        jsr KERNAL_CLRCHN       ; ROM: back to the screen
        inc file_line           ; on to the next line
        bne .line_counted       ; no carry into the high byte
        inc file_line+1
.line_counted
        jmp .next_line          ; and write it
.all_written
        jsr close_seq           ; close the file (the drive writes the rest)
        jsr read_drive_status   ; did it all work?
        bcs .close_failed       ; no answer
        beq .written            ; 00: yes
.close_failed
        jsr message_drive_status ; show the drive's message
        sec                     ; report: failed
        rts
.written
        clc                     ; report: written
        rts
.kernal_error
        ldx #<m_io_error
        ldy #>m_io_error
        jsr message_set         ; "i/o error"
        sec                     ; report: failed
        rts

; :w for the current file: write it (replacing it), then bring the
; cache up to date. Returns with carry set, and a message, on a failure.
!zone write_current
write_current
        jsr name_clear          ; its name for OPEN:
        lda #DOS_REPLACE
        jsr name_add            ; "@" (replace it),
        jsr name_add_prefix_colon ; "prefix:" (or ":"),
        jsr name_add_file_name  ; the file's name,
        ldx #<s_seq_write
        ldy #>s_seq_write
        jsr name_add_string     ; and ",s,w" (a SEQ file, to write)
        jsr write_seq           ; write it
        bcc .written            ; written
        rts                     ; failed (the message is set)
.written
        lda #0                  ; the SEQ file has every change now
        sta modified
        jsr sync_all            ; bring the cache up to date (with an REU: all of it)
        bcs .done               ; that failed (the message is set)
        jsr show_written        ; '"name" 12l, 345 written'
        clc                     ; report: written
.done   rts

; Show '"name" 12l, 345 written' (lines and bytes; "+" for the bytes when
; there are 65536 or more).
show_written
        lda #0
        sta message_len         ; a new message
        jsr message_add_file_name ; '"name"'
        lda #PET_SPACE
        jsr message_add_char    ; a space
        lda total_lines
        sta number
        lda total_lines+1
        sta number+1
        jsr message_add_number  ; the number of lines,
        lda #PET_LETTER_L
        jsr message_add_char    ; "l",
        lda #PET_COMMA
        jsr message_add_char    ; ",",
        lda #PET_SPACE
        jsr message_add_char    ; " "
        lda written_bytes+2     ; the bytes: too many to show?
        beq .show_bytes         ; no: show the number
        lda #PET_PLUS
        jsr message_add_char    ; yes: "+"
        jmp .add_written        ; and on to " written"
.show_bytes
        lda written_bytes
        sta number
        lda written_bytes+1
        sta number+1
        jsr message_add_number  ; the number of bytes
.add_written
        ldx #<m_written
        ldy #>m_written
        jmp message_add         ; " written" (returning from there)

;======================================================================
; The free blocks on the disk, for the header.
;======================================================================
; Read how many blocks are free on the disk. We open the directory of
; "$prefix:" plus a name no file has (on secondary address 0, as LOAD
; would): the drive sends its header line, no file lines, and then the
; "blocks free" line, whose line number is the count. free_state says
; how it went (FREE_VALID or FREE_FAILED).
!zone read_free_blocks
read_free_blocks
        sei                     ; note the time of this reading (with the
        lda JIFFY_LOW           ; clock's interrupt held off, so that it
        sta free_read_time      ; cannot tick while it is read)
        lda JIFFY_MIDDLE
        sta free_read_time+1
        lda JIFFY_HIGH
        sta free_read_time+2
        cli
        lda #FREE_FAILED        ; failed, until the count is in
        sta free_state
        jsr name_clear          ; the name for OPEN:
        lda #DOS_DIRECTORY
        jsr name_add            ; "$" (the directory),
        jsr name_add_prefix_colon ; "prefix:" (or ":"),
        lda #NAME_NOBODY_TYPES
        jsr name_add            ; and a name no file has
        lda #LF_DIR
        ldx device
        ldy #SA_DIRECTORY
        jsr KERNAL_SETLFS       ; ROM: file number, drive, secondary address
        lda name_len
        ldx #<name_buf
        ldy #>name_buf
        jsr KERNAL_SETNAM       ; ROM: the name
        jsr KERNAL_OPEN         ; ROM: open the directory
        bcs .close              ; refused (the KERNAL may still list it: close it)
        ldx #LF_DIR
        jsr KERNAL_CHKIN        ; ROM: read from it
        bcs .close              ; not possible: close it
        lda #0
        sta IO_STATUS
        sta last_line_char
        jsr KERNAL_CHRIN        ; ROM: skip the load address's low byte
        jsr KERNAL_CHRIN        ; ROM: and its high byte
        ; read the listing line by line: each line is a link (2 bytes), a
        ; line number (2 bytes), text and a 0; a link of 0 ends it
.next_line
        jsr KERNAL_CHRIN        ; ROM: the link's low byte
        tay
        jsr KERNAL_CHRIN        ; ROM: its high byte (the KERNAL sets the zero flag by it)
        bne .line_number        ; not 0: a line follows
        tya
        beq .listing_end        ; 0 and 0: the end of the listing
.line_number
        jsr KERNAL_CHRIN        ; ROM: the line number (the count, on the last line)
        sta free_blocks
        jsr KERNAL_CHRIN        ; ROM: its high byte
        sta free_blocks+1
        jsr KERNAL_CHRIN        ; ROM: the text's first character, kept
        sta last_line_char
        ; skip the rest of the text, up to its 0
.skip_text
        tax
        beq .next_line          ; the end of the line: on to the next
        lda IO_STATUS
        bne .listing_end        ; the end of the file, or an error: stop
        jsr KERNAL_CHRIN        ; ROM: the next character
        jmp .skip_text          ; and look at it
.listing_end
        jsr KERNAL_CLRCHN       ; ROM: back to the keyboard
.close  lda #LF_DIR
        jsr KERNAL_CLOSE        ; ROM: close the directory
        lda last_line_char      ; was the last line "blocks free"?
        cmp #PET_LETTER_B
        bne .done               ; no: the reading failed
        dec free_state          ; yes: FREE_FAILED becomes FREE_VALID
.done   rts

; Called while the editor waits for a key: read the free blocks again
; when FREE_BLOCKS_JIFFIES (5 minutes) have gone by since the last
; reading.
!zone free_blocks_idle
free_blocks_idle
        lda have_file
        beq .done               ; no file open: no disk to look at
        sei                     ; the time since the last reading (with the
        lda JIFFY_LOW           ; clock's interrupt held off, so that it
        sec                     ; cannot tick while it is read)
        sbc free_read_time
        tax
        lda JIFFY_MIDDLE
        sbc free_read_time+1
        tay
        lda JIFFY_HIGH
        sbc free_read_time+2
        cli
        bcc .due                ; the clock went past midnight (back to 0): read now
        bne .due                ; over 18 minutes: read now
        cpx #<FREE_BLOCKS_JIFFIES ; 5 minutes yet?
        tya
        sbc #>FREE_BLOCKS_JIFFIES
        bcc .done               ; not yet
.due    ldx #<read_free_blocks
        ldy #>read_free_blocks
        jmp idle_run            ; read them, then redraw the header (returning from there)
.done   rts
