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
; SPLICE - join NAME01, NAME02 ... (up to the first one missing) into NAME
; The parts can be on another drive, partition or path ("parts on:"),
; under the file's name or another one.
;
; The bytes are copied unchanged; only a part (not the last) that does
; not end with RETURN gets one, so its last line stays a line of its own.
; The result is written to "splice.tmp" and renamed to NAME at the end:
; stopping or an error leaves NAME as it was.
;======================================================================
!to "splice.prg", cbm
* = BASIC_START
        ; a one-line BASIC program, "2026 SYS 2061", that starts us
        !word basic_line_end, 2026 ; link to the next line; line number
        !byte BASIC_TOKEN_SYS
        !pet "2061"             ; the address of main, in decimal
        !byte 0                 ; the end of the line
basic_line_end
        !word 0                 ; no more lines

; Ask for the file to make and where its parts are, check everything that
; could go wrong, then join the parts.
!zone main
main    jsr start_up            ; variables, screen, drive
        ldx #<m_title
        ldy #>m_title
        jsr print               ; what the program does
        jsr show_drive          ; and which drive it uses
        ; ask for the file until its directory can be read (or the user quits)
.ask_file
        ldx #<m_ask
        ldy #>m_ask
        jsr ask_whole_file      ; which file to make?
        bcc .look_for_file      ; a name was typed
        jmp quit                ; the user quits
.look_for_file
        lda #0                  ; look in the file's directory
        sta scanning_parts
        jsr scan_directory      ; does it exist? has it a cache?
        bcs .ask_file           ; the directory cannot be read: ask again
        ; ask where the parts are until some are found
.ask_parts
        jsr ask_parts_place     ; where are the parts?
        lda #1                  ; look in the parts' directory
        sta scanning_parts
        jsr scan_directory      ; which parts exist? caches?
        bcs .ask_parts          ; the directory cannot be read: ask again
        ldx #0
        ; count the parts from 01 up to the first number that is missing
.count_parts
        inx
        cpx #FILE_SLOTS
        beq .counted            ; all 99 exist
        lda seq_exists,x
        bne .count_parts        ; this one exists: look at the next
.counted
        dex
        stx part_count
        bne .found              ; there are parts
        ldx #1                  ; not even part 01:
        jsr make_name           ; its name,
        jsr print_cur_name      ; "name01
        ldx #<m_none
        ldy #>m_none
        jsr print               ; : not found"
        jmp .ask_parts          ; and ask again
.found  ldx #<m_joins
        ldy #>m_joins
        jsr print               ; "joins name01 to name07"
        ldx #1
        jsr make_name           ; its name
        jsr print_cur_name      ; the first part
        lda part_count
        cmp #1
        beq .one_part           ; only one part: no "to"
        ldx #<m_to
        ldy #>m_to
        jsr print               ; " to "
        ldx part_count
        jsr make_name           ; its name
        jsr print_cur_name      ; the last part
.one_part
        jsr newline             ; end the line
        ldx part_count          ; a part after a gap is left out: say so
        ; look past the gap for any later part
.find_later
        inx
        cpx #FILE_SLOTS
        beq .no_gap             ; there is none
        lda seq_exists,x
        beq .find_later         ; not this number: look further
        stx file_no
        ldx #<m_missing
        ldy #>m_missing
        jsr print               ; "missing: "
        ldx part_count
        inx
        jsr make_name           ; its name
        jsr print_cur_name      ; the first missing part
        ldx #<m_left_out
        ldy #>m_left_out
        jsr print               ; "left out: "
        ldx file_no
        jsr make_name           ; its name
        jsr print_cur_name      ; the first part after the gap
        ldx #<m_and_on
        ldy #>m_and_on
        jsr print               ; " and on"
.no_gap lda #0                  ; unsaved vi64 edits in the parts or the file stop here
        sta first_file
        lda part_count
        sta last_file
        jsr check_caches        ; any unsaved edits?
        bcc .no_edits           ; no
        jmp quit                ; yes: they are listed; leave
.no_edits
        lda seq_exists
        beq .join               ; the file does not exist yet: no need to ask
        jsr print_file_name     ; "name exists. replace it (y/n)? "
        ldx #<m_exists
        ldy #>m_exists
        jsr print               ; " exists. replace it (y/n)? "
        jsr ask_yes_no          ; replace it?
        bcs .join               ; yes
        jmp quit                ; no: leave it as it is
.join   jsr splice_parts        ; join the parts
        jmp quit                ; and leave

;---------------------------------------------------------------- joining
; Join the parts into splice.tmp next to the file, then replace the file
; with it, delete the file's clean vi64 cache and show the totals.
!zone splice_parts
splice_parts
        lda #0
        ldx #total_bytes+2-total_lines
        ; clear the counters total_lines and total_bytes, byte by byte
.clear_counters
        sta total_lines,x
        dex
        bpl .clear_counters     ; more bytes to clear
        lda #1                  ; files are being changed from now on
        sta work_started
        ldx #0                  ; write "splice.tmp" next to the file
        jsr select_place        ; the file's place
        jsr dos_text_clear      ; build "@" + prefix (or ":") + "splice.tmp,s,w"
        lda #DOS_REPLACE
        jsr dos_text_add        ; "@": replace an old splice.tmp,
        jsr dos_text_add_prefix_colon ; where it goes,
        ldx #<s_temp_name
        ldy #>s_temp_name
        jsr dos_text_add_string ; its name,
        ldx #<s_seq_write
        ldy #>s_seq_write
        jsr dos_text_add_string ; ",s,w": write it as a SEQ file
        lda #LF_DST
        jsr open_file           ; open it
        bcc .output_open        ; open
        jmp quit                ; not open (the reason is printed): leave
.output_open
        lda #1
        sta output_open
        ldx #1
        ; copy each part into it, in order
.next_part
        stx current_part
        jsr select_file         ; the part's name and place
        jsr dos_text_clear      ; build prefix + name + ",s,r"
        jsr dos_text_add_prefix ; where it is,
        jsr dos_text_add_name   ; its name,
        ldx #<s_seq_read
        ldy #>s_seq_read
        jsr dos_text_add_string ; ",s,r": read it as a SEQ file
        lda #LF_SRC
        jsr open_file           ; open the part
        bcc .part_open          ; open
        jmp quit                ; not open (the reason is printed): leave
.part_open
        lda #0
        sta part_lines
        sta part_lines+1
        sta part_lines+2
        sta end_of_file
        lda #PET_RETURN         ; nothing read yet: no open line
        sta last_byte
        ; copy the part one buffer at a time until it ends
.next_buffer
        lda end_of_file
        bne .part_done          ; all of the part is copied
        jsr check_stop_key      ; RUN/STOP between buffers
        jsr fill_buffer         ; read the next piece of the part
        bcc .copy_buffer        ; read
        jmp report_read_error   ; a read error: report it and leave
.copy_buffer
        lda buffer_end          ; write all that was read
        sta data_end
        lda buffer_end+1
        sta data_end+1
        jsr write_run           ; to splice.tmp
        jmp .next_buffer        ; read more of the part
.part_done
        lda #LF_SRC
        jsr KERNAL_CLOSE        ; ROM: close the part
        lda last_byte           ; a middle part without a RETURN at its end?
        cmp #PET_RETURN
        beq .show_part          ; it ends with a RETURN
        lda current_part
        cmp part_count
        beq .show_part          ; the last part is left as it is
        jsr write_return        ; add the RETURN
.show_part
        jsr show_part_lines     ; "name01   500 lines"
        ldx current_part
        cpx part_count
        beq .all_copied         ; that was the last part
        inx
        bne .next_part          ; on to the next part
.all_copied
        lda #LF_DST
        jsr KERNAL_CLOSE        ; ROM: close splice.tmp
        lda #0
        sta output_open
        ldx #0                  ; from here on everything is in the file's place
        jsr select_file         ; the file's name and place
        jsr check_write_ok      ; did the drive take all of it?
        bcc .replace            ; yes
        jsr delete_temp         ; no (the reason is printed): drop splice.tmp
        jmp quit                ; and leave; the file is as it was
.replace
        lda seq_exists          ; the old file goes, splice.tmp takes its name
        beq .rename             ; there is no old file
        clc
        jsr delete_file         ; delete the old file
.rename jsr dos_text_clear      ; build "R" + prefix (or ":") + name "=splice.tmp"
        lda #DOS_RENAME
        jsr dos_text_add        ; "R",
        jsr dos_text_add_prefix_colon ; the place,
        jsr dos_text_add_name   ; the new name,
        lda #PET_EQUALS
        jsr dos_text_add        ; "=",
        ldx #<s_temp_name
        ldy #>s_temp_name
        jsr dos_text_add_string ; the old name
        jsr send_command        ; rename it
        bcs .rename_failed      ; the drive did not answer
        cmp #DOS_FIRST_ERROR
        bcc .renamed            ; renamed
        jsr print_drive_status  ; the drive refused: show why
.rename_failed
        ldx #<m_in_temp
        ldy #>m_in_temp
        jsr print               ; say where the joined text is
        lda #0                  ; nothing to undo now
        sta work_started
        jmp quit                ; and leave
.renamed
        lda #0                  ; done changing files
        sta work_started
        sta first_file          ; the file's clean vi64 cache goes too
        sta last_file
        jsr delete_clean_caches ; delete it
        ldx #<m_made
        ldy #>m_made
        jsr print               ; "made name"
        jsr print_file_name     ; the file's name
        jsr newline             ; end the line
        jmp show_totals         ; "1234 lines, 56789 bytes" (and return)

; Delete splice.tmp (in the current place).
delete_temp
        jsr dos_text_clear      ; build "S" + prefix (or ":") + "splice.tmp"
        lda #DOS_SCRATCH
        jsr dos_text_add        ; "S",
        jsr dos_text_add_prefix_colon ; the place,
        ldx #<s_temp_name
        ldy #>s_temp_name
        jsr dos_text_add_string ; the name
        jmp send_command        ; send it (and return from there)

; Called by quit. After a stop or an error: delete splice.tmp, and say
; that the file is as it was.
!zone cleanup
cleanup lda output_open
        beq .closed             ; splice.tmp is not open
        lda #LF_DST
        jsr KERNAL_CLOSE        ; ROM: close it
        lda #0
        sta output_open
        ldx #0
        jsr select_place        ; it is in the file's place
        jsr delete_temp         ; delete it
.closed lda work_started
        beq .done               ; nothing was being changed
        jsr print_file_name     ; "name is unchanged."
        ldx #<m_unchanged
        ldy #>m_unchanged
        jsr print               ; " is unchanged."
.done   rts

; Write one RETURN to the output file: for a part that does not end with
; one, so that its last line does not run into the next part's first.
!zone write_return
write_return
        ldx #LF_DST
        jsr KERNAL_CHKOUT       ; ROM: write to the output file
        lda #PET_RETURN
        sta last_byte
        jsr KERNAL_CHROUT       ; ROM: write the RETURN
        jsr KERNAL_CLRCHN       ; ROM: back to keyboard and screen
        jsr count_line          ; it ends a line
        jmp count_byte          ; and is one byte more (returning from there)

;---------------------------------------------------------------- texts
s_temp_name       !pet "splice.tmp", 0
m_title     !pet "splice: join name01, name02 ... into", PET_RETURN
            !pet "one file, name.", PET_RETURN
            !pet "#9 name: drive 9. _ or return: quit.", PET_RETURN
            !pet "parts on: return for next to the file,", PET_RETURN
            !pet "or #9, 3:, #9 3: ... and a new name.", PET_RETURN, PET_RETURN, 0
m_ask       !pet "file to make: ", 0
m_none      !pet ": not found", PET_RETURN, 0
m_joins     !pet "joins ", 0
m_to        !pet " to ", 0
m_missing   !pet "missing: ", 0
m_left_out  !pet PET_RETURN, "left out: ", 0
m_and_on    !pet " and on", PET_RETURN, 0
m_exists    !pet " exists.", PET_RETURN, "replace it (y/n)? ", 0
m_in_temp   !pet "the joined text is in splice.tmp", PET_RETURN, 0
m_made      !pet "made ", 0
m_unchanged !pet " is unchanged.", PET_RETURN, 0
