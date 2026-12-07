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
; SLICE - cut a SEQ file into parts of N lines: NAME01, NAME02 ... NAME99
; The parts go next to the file, or to another drive, partition or path
; ("parts on:"), under the file's name or another one.
;
; Every part but the last has exactly N lines (N RETURNs); the bytes are
; copied unchanged, so SPLICE joins the parts back into the same file.
; Old parts are replaced, and old parts above the new last one are
; deleted, so SPLICE never picks up a stale one (the list is shown and
; confirmed first).
;======================================================================
!to "slice.prg", cbm
* = BASIC_START
        ; a one-line BASIC program, "2026 SYS 2061", that starts us
        !word basic_line_end, 2026 ; link to the next line; line number
        !byte BASIC_TOKEN_SYS
        !pet "2061"             ; the address of main, in decimal
        !byte 0                 ; the end of the line
basic_line_end
        !word 0                 ; no more lines

; Ask for the file, the parts' place and the number of lines per part,
; check everything that could go wrong, then cut the file into parts.
!zone main
main
.max_digits = 5                 ; lines per part are at most 65535
        jsr start_up            ; variables, screen, drive
        ldx #<m_title
        ldy #>m_title
        jsr print               ; what the program does
        jsr show_drive          ; and which drive it uses
        ; ask for the file until one is found (or the user quits)
.ask_file
        ldx #<m_ask
        ldy #>m_ask
        jsr ask_whole_file      ; which file?
        bcc .look_for_file      ; a name was typed
        jmp quit                ; the user quits
.look_for_file
        lda #0                  ; look in the file's directory
        sta scanning_parts
        jsr scan_directory      ; is the file there? has it a cache?
        bcs .ask_file           ; the directory cannot be read: ask again
        lda seq_exists          ; the file must be there
        bne .ask_parts          ; it is
        jsr print_file_name     ; it is not: say so
        ldx #<m_no_seq_file
        ldy #>m_no_seq_file
        jsr print               ; ": no such seq file"
        jmp .ask_file           ; and ask again
        ; ask where the parts go until that directory can be read
.ask_parts
        jsr ask_parts_place     ; where do the parts go?
        lda #1                  ; look in the parts' directory
        sta scanning_parts
        jsr scan_directory      ; which parts exist already? caches?
        bcs .ask_parts          ; the directory cannot be read: ask again
        ; ask for the lines per part until the answer is usable
.ask_lines
        ldx #<m_lines_per_part
        ldy #>m_lines_per_part
        jsr print               ; the prompt
        ldx #.max_digits
        jsr read_line           ; let the user type the number
        bcc .check_number       ; typed
        jmp quit                ; cancelled: leave
.check_number
        jsr parse_number        ; a number from 1 to 65535?
        bcc .number_ok          ; yes
        ldx #<m_bad_number
        ldy #>m_bad_number
        jsr print               ; no: say what is possible
        jmp .ask_lines          ; and ask again
.number_ok
        lda number
        sta lines_per_part
        lda number+1
        sta lines_per_part+1
        ; More than 99 parts are possible only if the file has more bytes
        ; than 99 * N (a line is at least one byte): only then are the
        ; lines counted, which means reading the whole file once.
        jsr may_need_more_parts ; could the file need more than 99 parts?
        bcc .fits               ; no: go ahead
        lda counted_lines+2     ; counted already (a second try)?
        ora counted_lines+1
        ora counted_lines
        bne .compare            ; yes: no need to read the file again
        jsr count_file_lines    ; read the file and count its lines
.compare
        jsr check_99_parts      ; do 99 parts hold them?
        bcc .fits               ; yes: go ahead
        ldx #<counted_lines
        ldy #>counted_lines
        jsr print_counter       ; no: "12345 lines need more than 99 parts."
        ldx #<m_too_many_lines
        ldy #>m_too_many_lines
        jsr print               ; " lines need more than 99 parts. use at least "
        jsr print_min_lines     ; "use at least 125
        ldx #<m_per_part_end
        ldy #>m_per_part_end
        jsr print               ; lines per part."
        jmp .ask_lines          ; and ask again
.fits   lda #1                  ; unsaved vi64 edits in any part stop here
        sta first_file
        lda #MAX_PARTS
        sta last_file
        jsr check_caches        ; any part with unsaved edits?
        bcc .no_edits           ; no
        jmp quit                ; yes: they are listed; leave
.no_edits
        ldx #<m_old_parts
        ldy #>m_old_parts
        jsr print_old_parts     ; list the old parts, if there are any
        cmp #0
        beq .slice_it           ; there are none: no need to ask
        ldx #<m_go_on
        ldy #>m_go_on
        jsr print               ; "go on (y/n)? "
        jsr ask_yes_no          ; replace or delete them?
        bcs .slice_it           ; yes
        jmp quit                ; no: leave everything as it is
.slice_it
        jsr delete_clean_caches ; caches of parts that will change: vi64 rebuilds them
        jsr slice_file          ; cut the file
        jmp quit                ; and leave

; If there are old parts, print the heading at X/Y and list them.
; A = how many there are.
!zone print_old_parts
print_old_parts
        stx message_ptr
        sty message_ptr+1
        jsr count_old_parts     ; are there any?
        beq .done               ; no
        ldx message_ptr
        ldy message_ptr+1
        jsr print               ; the heading
        jsr list_old_parts      ; and the names
.done   rts

; Count the old parts (seq_exists 1 to 99). A = how many, and the
; result is 0 or not (for a branch).
!zone count_old_parts
count_old_parts
.found = scratch_c
        ldx #MAX_PARTS
        lda #0
        sta .found
        ; look at each part number, from 99 down to 1
.next_part
        lda seq_exists,x
        beq .part_done          ; no such part
        inc .found
.part_done
        dex
        bne .next_part          ; more part numbers to look at
        lda .found
        rts

;---------------------------------------------------------------- slicing
; Cut the file into parts: read it buffer by buffer and write each run of
; bytes to the part it belongs in, opening the next part when one is
; full. Then delete old parts above the new last one and show totals.
!zone slice_file
slice_file
        lda #0
        ldx #part_count-total_lines
        ; clear the counters from total_lines up to part_count, byte by byte
.clear_counters
        sta total_lines,x
        dex
        bpl .clear_counters     ; more bytes to clear
        sta end_of_file
        sta output_open
        jsr open_source         ; open the file for reading
        ; read the file one buffer at a time until it ends
.next_buffer
        lda end_of_file
        bne .file_done          ; all of the file is read
        jsr check_stop_key      ; RUN/STOP between buffers
        jsr fill_buffer         ; read the next piece of the file
        bcc .next_run           ; read
        jmp source_read_error   ; a read error: report it and leave
        ; write the buffer out run by run (a run ends where a part ends)
.next_run
        lda data_ptr            ; is the buffer used up?
        cmp buffer_end
        bne .data_left          ; no
        lda data_ptr+1
        cmp buffer_end+1
        beq .next_buffer        ; yes: read more of the file
.data_left
        lda output_open
        bne .part_open          ; a part is open for writing
        jsr open_part           ; open the next part
.part_open
        jsr find_split          ; how much of this part is in the buffer?
        php                     ; (keep "the part is complete")
        jsr write_run           ; write that much to the part
        plp
        bcc .next_run           ; the part goes on: next run
        jsr close_part          ; N lines are written: the part is done
        jmp .next_run           ; next run
.file_done
        lda #LF_SRC
        jsr KERNAL_CLOSE        ; ROM: close the file
        lda output_open
        beq .all_closed         ; no part is open
        jsr close_part          ; the last part is done
.all_closed
        lda #0                  ; nothing is being changed any more
        sta work_started
        lda part_count
        bne .delete_old         ; parts were made
        jsr print_file_name     ; the file was empty: say so
        ldx #<m_empty
        ldy #>m_empty
        jmp print               ; (and return from there)
.delete_old
        ldx part_count
        ; delete the old parts above the new last one, one by one
.next_old
        inx
        cpx #FILE_SLOTS
        beq .totals             ; all part numbers looked at
        lda seq_exists,x
        beq .next_old           ; no old part with this number
        stx file_no
        jsr select_file         ; its name and place
        clc
        jsr delete_file         ; delete it
        ldx #<m_deleted
        ldy #>m_deleted
        jsr print               ; "deleted "
        jsr print_cur_name      ; its name
        jsr newline             ; one name to a line
        ldx file_no
        jmp .next_old           ; on to the next part number
.totals lda part_count
        jsr print_byte_value    ; "5
        ldx #<m_parts
        ldy #>m_parts
        jsr print               ; parts: "
        jmp show_totals         ; "1234 lines, 56789 bytes" (and return)

; Open the file to slice for reading. On failure the reason is printed
; and the program ends.
!zone open_source
open_source
        ldx #0
        jsr select_file         ; the whole file's name and place
        jsr dos_text_clear      ; build prefix + name + ",s,r"
        jsr dos_text_add_prefix ; where it is,
        jsr dos_text_add_name   ; its name,
        ldx #<s_seq_read
        ldy #>s_seq_read
        jsr dos_text_add_string ; ",s,r": read it as a SEQ file
        lda #LF_SRC
        jsr open_file           ; open it
        bcc .done               ; open
        jmp quit                ; not open (the reason is printed): leave
.done   rts

; Find where the current run ends: right after the RETURN that completes
; the part's N lines (returns with carry set), or at the end of the data
; in the buffer (carry clear). data_end is set to that place.
!zone find_split
find_split
        lda data_ptr
        sta data_end
        lda data_ptr+1
        sta data_end+1
        ldy #0
        ; look at one byte after another for the RETURN that ends the part
.next_byte
        lda data_end
        cmp buffer_end
        bne .look               ; data left in the buffer
        lda data_end+1
        cmp buffer_end+1
        bne .look               ; data left in the buffer
        clc                     ; report: the run ends with the buffer
        rts
.look   lda (data_end),y
        inc data_end
        bne .is_return          ; still within the same 256 bytes
        inc data_end+1
.is_return
        cmp #PET_RETURN
        bne .next_byte          ; not the end of a line
        inc lines_so_far        ; one more line in this part
        bne .check_count        ; no carry into the next byte
        inc lines_so_far+1
.check_count
        lda lines_so_far
        cmp lines_per_part
        bne .next_byte          ; the part is not full yet
        lda lines_so_far+1
        cmp lines_per_part+1
        bne .next_byte          ; the part is not full yet
        sec                     ; report: the part is complete
        rts

; Open the next part for writing ("@:" replaces an old one). More than 99
; parts, or a part that cannot be opened, ends the program.
!zone open_part
open_part
        inc part_count
        ldx part_count
        cpx #FILE_SLOTS
        bcc .number_ok          ; 99 or fewer
        ldx #<m_over_99
        ldy #>m_over_99
        jsr print               ; a 100th part would be needed: stop
        jmp quit                ; (only if the file grew since it was counted)
.number_ok
        jsr select_file         ; the part's name and place
        jsr dos_text_clear      ; build "@" + prefix (or ":") + name + ",s,w"
        lda #DOS_REPLACE
        jsr dos_text_add        ; "@": replace an old part of that name,
        jsr dos_text_add_prefix_colon ; where it goes,
        jsr dos_text_add_name   ; its name,
        ldx #<s_seq_write
        ldy #>s_seq_write
        jsr dos_text_add_string ; ",s,w": write it as a SEQ file
        lda #LF_DST
        jsr open_file           ; open it
        bcc .opened             ; open
        jmp quit                ; not open (the reason is printed): leave
.opened lda #1
        sta output_open
        sta work_started        ; parts are being replaced from now on
        lda #0
        sta lines_so_far
        sta lines_so_far+1
        sta part_lines
        sta part_lines+1
        sta part_lines+2
        lda #PET_RETURN         ; nothing written yet: no open line
        sta last_byte
        rts

; Close the part being written, check that the drive took all of it, and
; show its line count. A drive error ends the program.
!zone close_part
close_part
        lda #LF_DST
        jsr KERNAL_CLOSE        ; ROM: close the part
        lda #0
        sta output_open
        ldx part_count          ; the parts' drive
        jsr select_place        ; to ask the parts' drive about the part
        jsr check_write_ok      ; did the drive take all of it?
        bcc .written            ; yes
        jmp quit                ; no (the reason is printed): leave
.written
        jmp show_part_lines     ; "name01   500 lines" (and return from there)

; Called by quit. After a stop or an error while writing: delete the part
; that was being written, and say that the parts are incomplete.
!zone cleanup
cleanup lda output_open
        beq .closed             ; no part is open
        lda #LF_DST
        jsr KERNAL_CLOSE        ; ROM: close the half-written part
        lda #0
        sta output_open
        ldx part_count
        jsr select_file         ; its name and place
        clc
        jsr delete_file         ; delete it
.closed lda work_started
        beq .done               ; nothing was changed
        ldx #<m_incomplete
        ldy #>m_incomplete
        jsr print               ; say what to do now
.done   rts

;---------------------------------------------------------------- counting
; Could the file need more than 99 parts? Only if it has more bytes than
; 99 * N: every line is at least one byte (its RETURN). The file's size is
; known only in blocks of 254 bytes, so blocks * 254 is compared with
; 99 * N. Returns with carry set if it could; lines_in_99_parts = 99 * N.
!zone may_need_more_parts
may_need_more_parts
.twice_blocks    = scratch_word ; blocks * 2 (first two bytes)
.twice_blocks_hi = scratch_a    ; (its third byte)
        lda #0
        sta lines_in_99_parts
        sta lines_in_99_parts+1
        sta lines_in_99_parts+2
        ldx #MAX_PARTS
        ; add N to the total 99 times
.add_part
        clc
        lda lines_in_99_parts
        adc lines_per_part
        sta lines_in_99_parts
        lda lines_in_99_parts+1
        adc lines_per_part+1
        sta lines_in_99_parts+1
        lda lines_in_99_parts+2
        adc #0
        sta lines_in_99_parts+2
        dex
        bne .add_part           ; more times to add
        lda #0                  ; number = blocks * 256 - blocks * 2
        sta number
        lda file_blocks
        sta number+1
        lda file_blocks+1
        sta number+2
        lda file_blocks
        asl
        sta .twice_blocks
        lda file_blocks+1
        rol
        sta .twice_blocks+1
        lda #0
        rol
        sta .twice_blocks_hi
        sec
        lda number
        sbc .twice_blocks
        sta number
        lda number+1
        sbc .twice_blocks+1
        sta number+1
        lda number+2
        sbc .twice_blocks_hi
        sta number+2
        ; and on into compare_with_limit: is that more than 99 * N?

; Returns with carry set if "number" is more than lines_in_99_parts.
!zone compare_with_limit
compare_with_limit
        sec
        lda lines_in_99_parts   ; work out lines_in_99_parts - number:
        sbc number              ; it borrows if number is the bigger one
        lda lines_in_99_parts+1
        sbc number+1
        lda lines_in_99_parts+2
        sbc number+2
        bcc .more               ; it borrowed: number is more
        clc                     ; report: not more
        rts
.more   sec                     ; report: more
        rts

; Do 99 parts of N lines hold all the counted lines? Returns with carry
; set if they do not.
!zone check_99_parts
check_99_parts
        ldx #2
        ; copy the three bytes of the count into "number"
.copy   lda counted_lines,x
        sta number,x
        dex
        bpl .copy               ; until all three are copied
        jmp compare_with_limit  ; more lines than 99 parts hold? (returns from there)

; Read the whole file once and count its lines into counted_lines (a
; last line without a RETURN counts too), and show the count.
!zone count_file_lines
count_file_lines
        ldx #<m_counting
        ldy #>m_counting
        jsr print               ; "counting lines... "
        lda #0
        sta end_of_file
        sta counted_lines
        sta counted_lines+1
        sta counted_lines+2
        lda #PET_RETURN         ; nothing read yet: no open line
        sta last_byte
        jsr open_source         ; open the file
        ; read the file one buffer at a time until it ends
.next_buffer
        lda end_of_file
        bne .file_done          ; all of the file is read
        jsr check_stop_key      ; RUN/STOP between buffers
        jsr fill_buffer         ; read the next piece of the file
        bcc .next_byte          ; read
        jmp source_read_error   ; a read error: report it and leave
        ; count the RETURNs in the buffer, byte by byte
.next_byte
        lda data_ptr
        cmp buffer_end
        bne .look               ; data left in the buffer
        lda data_ptr+1
        cmp buffer_end+1
        beq .next_buffer        ; the buffer is used up: read more
.look   ldy #0
        lda (data_ptr),y
        sta last_byte
        cmp #PET_RETURN
        bne .advance            ; not the end of a line
        jsr add_counted_line    ; a line ends here
.advance
        inc data_ptr
        bne .next_byte          ; still within the same 256 bytes
        inc data_ptr+1
        bne .next_byte          ; (always taken) on to the next byte
.file_done
        lda #LF_SRC
        jsr KERNAL_CLOSE        ; ROM: close the file
        lda last_byte
        cmp #PET_RETURN
        beq .show               ; the file ends with a RETURN
        jsr add_counted_line    ; a last line without a RETURN counts too
.show   ldx #<counted_lines
        ldy #>counted_lines
        jsr print_counter       ; the count
        ldx #<m_lines
        ldy #>m_lines
        jsr print               ; " lines"
        jmp newline             ; end the line (and return from there)

; A read error on the whole file: read the status from the file's drive,
; report it and leave.
source_read_error
        ldx #0
        jsr select_place        ; the whole file's drive
        jmp report_read_error   ; report it and leave

; Count one more line in counted_lines.
!zone add_counted_line
add_counted_line
        inc counted_lines
        bne .done               ; no carry into the next byte
        inc counted_lines+1
        bne .done               ; no carry into the third byte
        inc counted_lines+2
.done   rts

; Print the fewest lines per part that fit in 99 parts: the counted
; lines divided by 99, rounded up.
!zone print_min_lines
print_min_lines
.bits = 24                      ; the count has 24 bits
        ldx #2
        ; copy the three bytes of the count into "number"
.copy   lda counted_lines,x
        sta number,x
        dex
        bpl .copy               ; until all three are copied
        lda #0                  ; divide "number" by 99, keeping the remainder:
        ldx #.bits
        ; long division, one bit of the number at a time, highest first
.next_bit
        asl number
        rol number+1
        rol number+2
        rol
        cmp #MAX_PARTS
        bcc .bit_done           ; 99 does not fit: this bit of the result is 0
        sbc #MAX_PARTS          ; it fits: take it away,
        inc number              ; and this bit of the result is 1
.bit_done
        dex
        bne .next_bit           ; more bits to go
        cmp #0
        beq .print              ; no remainder: no rounding up
        inc number              ; round up
        bne .print              ; no carry into the next byte
        inc number+1
        bne .print              ; no carry into the third byte
        inc number+2
.print  lda #0                  ; no minimum width
        jmp print_number        ; print it (and return from there)

; Read a whole number from the typed line (blanks around it are fine):
; 1 to 65535, into "number". Returns with carry set if the line is not
; such a number.
!zone parse_number
parse_number
.digits_seen = scratch_b
.digit       = scratch_a
.times_one   = scratch_word     ; the number before it is multiplied by 10
        ldx #0
        jsr skip_blanks         ; skip blanks before the number
        lda #0
        sta number
        sta number+1
        sta .digits_seen
        ; take the digits one by one: number = number * 10 + digit
.next_digit
        cpx input_len
        beq .end_of_number      ; the end of the line
        lda input_buf,x
        cmp #PET_SPACE
        beq .end_of_number      ; a blank ends the number
        sec
        sbc #PET_ZERO
        cmp #DIGITS_IN_BASE
        bcs .not_a_number       ; not a digit
        sta .digit
        lda number              ; number * 10 = (number * 4 + number) * 2
        sta .times_one
        lda number+1
        sta .times_one+1
        asl number
        rol number+1
        bcs .not_a_number       ; too big
        asl number
        rol number+1
        bcs .not_a_number       ; too big
        clc
        lda number
        adc .times_one
        sta number
        lda number+1
        adc .times_one+1
        sta number+1
        bcs .not_a_number       ; too big
        asl number
        rol number+1
        bcs .not_a_number       ; too big
        clc
        lda number
        adc .digit
        sta number
        lda number+1
        adc #0
        sta number+1
        bcs .not_a_number       ; too big
        inc .digits_seen
        inx
        bne .next_digit         ; on to the next character
.end_of_number
        jsr skip_blanks         ; blanks after the number are fine
        cpx input_len
        bne .not_a_number       ; something else follows the number
        lda .digits_seen
        beq .not_a_number       ; there were no digits
        lda number
        ora number+1
        beq .not_a_number       ; 0 is not allowed
        clc                     ; report: a number
        rts
.not_a_number
        sec                     ; report: not a number
        rts

; List the names of the old parts (those in seq_exists, 1 to 99), as many
; to a line as fit. A = how many there are.
!zone list_old_parts
list_old_parts
.listed = scratch_c
        lda #0
        sta .listed
        sta list_column
        ldx #1
        ; look at each part number in turn
.next_part
        stx file_no
        lda seq_exists,x
        beq .part_done          ; no such part
        jsr make_name           ; its name
        lda list_column
        beq .print_name         ; the start of a line: no blank needed
        sec                     ; room for a blank and the name on this line?
        adc cur_name_len
        cmp #SCREEN_WIDTH
        bcc .blank              ; yes
        jsr newline             ; no: start a new line
        lda #0
        sta list_column
        beq .print_name         ; (always taken) the name starts the line
.blank  jsr space               ; a blank between names
        inc list_column
.print_name
        jsr print_cur_name      ; the part's name
        lda list_column
        clc
        adc cur_name_len
        sta list_column
        inc .listed
.part_done
        ldx file_no
        inx
        cpx #FILE_SLOTS
        bne .next_part          ; more part numbers to look at
        lda list_column
        beq .done               ; the last line is ended already
        jsr newline             ; end the last line
.done   lda .listed
        rts

;---------------------------------------------------------------- texts
m_title     !pet "slice: cut a seq file into parts of", PET_RETURN
            !pet "n lines each, name01 to name99.", PET_RETURN
            !pet "#9 name: drive 9. _ or return: quit.", PET_RETURN
            !pet "parts on: return for next to the file,", PET_RETURN
            !pet "or #9, 3:, #9 3: ... and a new name.", PET_RETURN, PET_RETURN, 0
m_ask       !pet "file to slice: ", 0
m_no_seq_file
            !pet ": no such seq file", PET_RETURN, 0
m_lines_per_part
            !pet "lines per part: ", 0
m_bad_number
            !pet "1 to 65535, please", PET_RETURN, 0
m_counting  !pet "counting lines... ", 0
m_too_many_lines
            !pet " lines need more than 99 parts.", PET_RETURN
            !pet "use at least ", 0
m_per_part_end
            !pet " lines per part.", PET_RETURN, 0
m_old_parts !pet "old parts to replace or delete:", PET_RETURN, 0
m_go_on     !pet "go on (y/n)? ", 0
m_over_99   !pet PET_RETURN, "more than 99 parts: stopped.", PET_RETURN, 0
m_empty     !pet " is empty: nothing written.", PET_RETURN, 0
m_deleted   !pet "deleted ", 0
m_parts     !pet " parts: ", 0
m_incomplete
            !pet "the parts are incomplete: slice again.", PET_RETURN, 0
