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
; The command line on the status row: : commands, / and ? searches, the
; file prompt. X/Y = the prompt (0-terminated). Returns with carry set
; if it was cancelled; else the line is in cmdline (0-terminated), its
; length in cmdline_len.
;======================================================================
!zone cmdline_read
cmdline_read
.width       = scratch3         ; the columns left after the prompt
.first_shown = scratch4         ; the first character of the line shown
        stx text_ptr
        sty text_ptr+1
        ldy #0
        ; copy the prompt, byte by byte
.copy_prompt
        lda (text_ptr),y
        beq .prompt_copied      ; the end of the prompt
        sta cmdline_prompt,y
        iny
        bne .copy_prompt        ; the next
.prompt_copied
        sty cmdline_prompt_len
        lda #0                  ; the line is empty
        sta cmdline_len
        ; show the prompt and the line, then take a key, until RETURN
        ; or a cancel
.redraw ldy #SCREEN_WIDTH-1
        lda #SCREEN_SPACE
        ; clear the status row, from its end
.clear  sta STATUS_LINE,y
        dey
        bpl .clear              ; the column before
        ldy #0
        ; show the prompt, character by character
.show_prompt
        cpy cmdline_prompt_len
        beq .prompt_shown       ; all of it
        lda cmdline_prompt,y
        jsr petscii_to_screen   ; (as a screen code)
        sta STATUS_LINE,y
        iny
        bne .show_prompt        ; the next
.prompt_shown
        lda #SCREEN_WIDTH-1     ; the columns left for the line (the last
        sec                     ; is kept for the cursor)
        sbc cmdline_prompt_len
        sta .width
        lda cmdline_len         ; a long line: show only its end
        sec
        sbc .width
        bcs .first_set          ; (from this character)
        lda #0                  ; a short line: all of it
.first_set
        sta .first_shown
        tax
        ; show the line, character by character
.show_char
        cpx cmdline_len
        beq .line_shown         ; all of it
        lda cmdline,x
        jsr petscii_to_screen   ; (as a screen code)
        sta STATUS_LINE,y
        inx
        iny
        bne .show_char          ; the next
.line_shown
        tya                     ; the cursor after it
        clc
        adc #<STATUS_LINE
        sta cursor_ptr
        lda #>STATUS_LINE
        adc #0
        sta cursor_ptr+1
        jsr get_key             ; wait for a key
        cmp #KEY_RETURN
        beq .done               ; RETURN: the line is complete
        cmp #KEY_ESC
        beq .cancel             ; ESC: cancel
        cmp #KEY_STOP
        beq .cancel             ; RUN/STOP: cancel
        cmp #KEY_DEL
        beq .backspace          ; DEL: delete the last character
        cmp #KEY_CTRL_V
        beq .literal            ; CTRL-V: a character by its code
        cmp #KEY_LEFT
        beq .redraw             ; the cursor keys do nothing here
        cmp #KEY_RIGHT
        beq .redraw             ; (ignored)
        cmp #KEY_UP
        beq .redraw             ; (ignored)
        cmp #KEY_DOWN
        beq .redraw             ; (ignored)
.add    ldx cmdline_len         ; any other key: add it to the line
        cpx #CMDLINE_MAX
        bcc .room               ; there is room
        jmp .redraw             ; the line is full: ignored
.room   sta cmdline,x
        inc cmdline_len
        jmp .redraw             ; show it
.literal
        jsr get_literal         ; the character
        jmp .add                ; add it
.backspace
        lda cmdline_len
        beq .cancel             ; DEL on an empty line: cancel, as vim does
        dec cmdline_len
        jmp .redraw             ; show the shorter line
.done   ldx cmdline_len         ; end the line with a 0
        lda #0
        sta cmdline,x
        clc                     ; report: a line
        rts
.cancel lda #0                  ; no line
        sta cmdline_len
        sta cmdline
        sec                     ; report: cancelled
        rts

;======================================================================
; Normal mode commands that use the command line
;======================================================================
; :: take an ex command on the command line and carry it out.
; Everything waiting (in the REU, or in memory) goes to the disk first;
; if that fails, the error is shown, and a second : opens the command
; line anyway.
!zone command_colon
command_colon
        lda #0                  ; not repeated by '.'
        sta recording
        jsr reu_routed          ; do writes wait in the REU?
        bcs .flush              ; yes: all of them to the disk
        jsr ram_waiting         ; no: does anything wait in memory?
        beq .ready              ; no
.flush  jsr sync_all            ; yes: all of it to the disk
        bcc .ready              ; done
        lda colon_sync_failed   ; it failed:
        bne .ready              ; the second time, go on anyway
        inc colon_sync_failed   ; the first time, stop (the error shows)
        rts
.ready  lda #0
        sta colon_sync_failed
        ldx #<prompt_colon
        ldy #>prompt_colon
        jsr cmdline_read        ; ":" and the command
        bcs .done               ; cancelled
        jsr ex_command          ; carry it out
.done   lda #0                  ; not repeated by '.'
        sta did_change
        rts

; /: search forward for a pattern typed on the command line; ?: search
; backward. An empty pattern searches for the last one again.
!zone command_search
command_search_forward
        lda #SEARCH_FORWARD
        beq .direction_set      ; (always taken)
command_search_back
        lda #SEARCH_BACKWARD
.direction_set
        sta search_dir
        lda #0                  ; not repeated by '.'
        sta recording
        ldx #<prompt_slash      ; the prompt: "/"
        ldy #>prompt_slash
        lda search_dir
        beq .prompt_set         ; (forward)
        ldx #<prompt_question   ; or "?"
        ldy #>prompt_question
.prompt_set
        jsr cmdline_read        ; the pattern
        bcs .done               ; cancelled
        lda cmdline_len
        beq .search             ; empty: the last pattern again
        cmp #SEARCH_MAX+1
        bcc .length_set         ; it fits
        lda #SEARCH_MAX         ; too long: its start
.length_set
        sta search_len
        tax
        dex
        ; copy it into search_pattern, the last byte first
.copy_pattern
        lda cmdline,x
        sta search_pattern,x
        dex
        bpl .copy_pattern       ; the byte before
.search lda search_dir          ; n goes this way from now on
        sta last_search_dir
        jsr motion_search       ; search for it
        bcs .done               ; not found
        jsr apply_motion        ; found: the cursor goes there
.done   rts

; *: search forward for the word under the cursor; #: backward.
!zone command_search_word
command_search_word
        lda #SEARCH_FORWARD
        beq .direction_set      ; (always taken)
command_search_word_back
        lda #SEARCH_BACKWARD
.direction_set
        sta search_dir
        lda #0                  ; words of letters and digits
        sta big_word
        ldx cursor_col
        cpx LINE_BUF+IMAGE_LEN
        bcs .done               ; no character under the cursor
        lda LINE_BUF+IMAGE_TEXT,x
        jsr char_class          ; what is under the cursor?
        cmp #CLASS_WORD
        bne .done               ; not a word
        ; go back to the start of the word
.word_start
        txa
        beq .start_found        ; the start of the line
        lda LINE_BUF+IMAGE_TEXT-1,x ; the character before
        jsr char_class          ; (its class)
        cmp #CLASS_WORD
        bne .start_found        ; not a word character: the word starts here
        dex
        jmp .word_start         ; it is: look at the one before
.start_found
        ldy #0
        ; copy the word into search_pattern (at most SEARCH_MAX characters)
.copy_char
        cpx LINE_BUF+IMAGE_LEN
        beq .copied             ; the end of the line
        lda LINE_BUF+IMAGE_TEXT,x
        jsr char_class          ; (its class)
        cmp #CLASS_WORD
        bne .copied             ; the end of the word
        lda LINE_BUF+IMAGE_TEXT,x
        sta search_pattern,y
        inx
        iny
        cpy #SEARCH_MAX
        bcc .copy_char          ; the next, while there is room
.copied sty search_len
        lda search_dir          ; n goes this way from now on
        sta last_search_dir
        jsr motion_search       ; search for it
        bcs .done               ; not found
        jsr apply_motion        ; found: the cursor goes there
.done   rts

; ZZ: write the file if it changed, and quit (as :x); ZQ: quit without
; writing (as :q!).
!zone command_zz
command_zz
        jsr get_key             ; the second key
        cmp #KEY_SHIFT_Z
        bne .not_zz             ; not Z
        jmp ex_exit             ; ZZ (returning from there)
.not_zz cmp #KEY_SHIFT_Q
        bne .done               ; not Q either: no command
        jmp quit_editor         ; ZQ (returning from there)
.done   rts

;----------------------------------------------------------------------
; Scrolling: CTRL-F, CTRL-B (a screen less two lines down or up), CTRL-D,
; CTRL-U (half a screen), CTRL-E, CTRL-Y (one line). The cursor stays in
; the text and on the screen.
!zone scroll
command_page_down
        clc                     ; the screen moves down
        lda top_line
        adc #TEXT_ROWS-2
        sta top_line
        bcc .moved_down         ; no carry into the high byte
        inc top_line+1
.moved_down
        jsr clamp_top_line      ; (not past the last line)
        lda top_line            ; the cursor on its top line
        sta cursor_line
        lda top_line+1
        sta cursor_line+1
        jmp scroll_done         ; finish
command_page_up
        sec                     ; the screen moves up
        lda top_line
        sbc #TEXT_ROWS-2
        sta top_line
        lda top_line+1
        sbc #0
        sta top_line+1
        bcs .moved_up           ; not above the first line
        lda #0                  ; above it: the first line
        sta top_line
        sta top_line+1
.moved_up
        clc                     ; the cursor on its bottom row
        lda top_line
        adc #TEXT_ROWS-1
        sta cursor_line
        lda top_line+1
        adc #0
        sta cursor_line+1
        jmp scroll_done         ; finish
command_half_page_down
        clc                     ; the screen moves down half a screen
        lda top_line
        adc #TEXT_ROWS/2
        sta top_line
        bcc .half_down          ; no carry into the high byte
        inc top_line+1
.half_down
        jsr clamp_top_line      ; (not past the last line)
        clc                     ; and the cursor with it
        lda cursor_line
        adc #TEXT_ROWS/2
        sta cursor_line
        bcs .cursor_carry       ; a carry into the high byte
        jmp scroll_done         ; finish
.cursor_carry
        inc cursor_line+1
        jmp scroll_done         ; finish
command_half_page_up
        sec                     ; the screen moves up half a screen
        lda top_line
        sbc #TEXT_ROWS/2
        sta top_line
        lda top_line+1
        sbc #0
        sta top_line+1
        bcs .half_up            ; not above the first line
        lda #0                  ; above it: the first line
        sta top_line
        sta top_line+1
.half_up
        sec                     ; and the cursor with it
        lda cursor_line
        sbc #TEXT_ROWS/2
        sta cursor_line
        lda cursor_line+1
        sbc #0
        sta cursor_line+1
        bcs scroll_done         ; not above the first line: finish
        lda #0                  ; above it: the first line
        sta cursor_line
        sta cursor_line+1
        jmp scroll_done         ; finish
command_scroll_line_down
        clc                     ; the screen moves down a line
        lda top_line
        adc #1
        sta top_line
        bcc .line_down          ; no carry into the high byte
        inc top_line+1
.line_down
        jsr clamp_top_line      ; (not past the last line)
        lda cursor_line         ; is the cursor above the screen now?
        cmp top_line
        lda cursor_line+1
        sbc top_line+1
        bcs scroll_done         ; no: finish
        lda top_line            ; yes: onto the top line
        sta cursor_line
        lda top_line+1
        sta cursor_line+1
        jmp scroll_done         ; finish
command_scroll_line_up
.bottom_line = scratch3         ; the line on the bottom row (2 bytes)
        lda top_line
        ora top_line+1
        beq scroll_done         ; at the first line already: finish
        lda top_line            ; the screen moves up a line
        bne .line_up            ; no borrow from the high byte
        dec top_line+1
.line_up
        dec top_line
        clc                     ; is the cursor below the screen now?
        lda top_line
        adc #TEXT_ROWS-1
        sta .bottom_line
        lda top_line+1
        adc #0
        sta .bottom_line+1
        lda .bottom_line
        cmp cursor_line
        lda .bottom_line+1
        sbc cursor_line+1
        bcs scroll_done         ; no: finish
        lda .bottom_line        ; yes: onto the bottom line
        sta cursor_line
        lda .bottom_line+1
        sta cursor_line+1
; After a scroll: the cursor stays in the text, in the column it wants,
; and the whole screen is redrawn.
scroll_done
        lda cursor_line         ; past the last line?
        cmp total_lines
        lda cursor_line+1
        sbc total_lines+1
        bcc .in_text            ; no
        sec                     ; yes: on the last line
        lda total_lines
        sbc #1
        sta cursor_line
        lda total_lines+1
        sbc #0
        sta cursor_line+1
.in_text
        lda want_col
        sta cursor_col
        lda #0
        sta redraw_from
        rts
; The top line may not be past the last line.
clamp_top_line
        lda top_line
        cmp total_lines
        lda top_line+1
        sbc total_lines+1
        bcc .top_ok             ; it is not
        sec                     ; it is: the last line at the top
        lda total_lines
        sbc #1
        sta top_line
        lda total_lines+1
        sbc #0
        sta top_line+1
.top_ok rts

!zone command_misc
; CTRL-G: show '"name" 123 lines [modified] - line 45'.
command_file_info
        jsr show_file_info      ; '"name" 123 lines [modified]'
        ldx #<m_dash_line
        ldy #>m_dash_line
        jsr message_add         ; " - line "
        clc                     ; the cursor's line, counted from 1
        lda cursor_line
        adc #1
        sta number
        lda cursor_line+1
        adc #0
        sta number+1
        jmp message_add_number  ; (returning from there)
; CTRL-L: redraw the whole screen.
command_redraw
        jsr screen_init         ; clear it
        lda #0
        sta redraw_from         ; and draw every row
        rts

;======================================================================
; Ex commands (the : command line)
;======================================================================
; Carry out the ex command in cmdline: a line number, $, %s, s, @, or a
; command word from ex_command_table (w, q, x, e ...), maybe with ! after
; it and an argument.
!zone ex_command
ex_command
.routine_low = scratch1         ; the low byte of the command's routine
        ldx #0
        jsr skip_spaces         ; (leading spaces)
        lda cmdline,x
        bne .not_empty          ; there is a command
        rts                     ; an empty line: nothing to do
.not_empty
        cmp #PET_PERCENT
        bne .not_percent        ; not %
        lda cmdline+1,x
        cmp #KEY_S
        beq .substitute_all     ; %s
        jmp .bad                ; % without s: not a command
.substitute_all
        inx                     ; past "%s"
        inx
        lda #1                  ; on every line
        sta substitute_all_lines
        jmp ex_substitute       ; (returning from there)
.not_percent
        cmp #KEY_S
        bne .not_s              ; not s
        lda cmdline+1,x
        jsr is_letter           ; is a letter next?
        bcs .not_s              ; s and a letter: a command word
        inx                     ; s/pattern/text/: past the s
        lda #0                  ; on the cursor's line
        sta substitute_all_lines
        jmp ex_substitute       ; (returning from there)
.not_s  cmp #PET_DOLLAR
        bne .not_dollar         ; not $
        sec                     ; $: the last line
        lda total_lines
        sbc #1
        sta line_no
        lda total_lines+1
        sbc #0
        sta line_no+1
        jmp ex_goto             ; go there (returning from there)
.not_dollar
        cmp #PET_AT
        bne .not_at             ; not @
        inx                     ; @: a disk command, after the @ and spaces
        jsr skip_spaces         ; (spaces)
        stx ex_argument
        jmp ex_disk_command     ; (returning from there)
.not_at jsr is_digit            ; a digit?
        bcc .word               ; not a number: a command word
        jsr parse_number        ; a line number
        lda line_no
        ora line_no+1
        bne .count_from_1       ; :1 and up
        jmp ex_goto             ; :0: the first line (returning from there)
.count_from_1
        lda line_no             ; :N is line N-1 (lines count from 0 here)
        bne .low_byte           ; no borrow from the high byte
        dec line_no+1
.low_byte
        dec line_no
        jmp ex_goto             ; go there (returning from there)
.word   ldy #0
        ; take the command word, letter by letter
.word_letter
        lda cmdline,x
        jsr is_letter           ; a letter?
        bcc .word_taken         ; no: the word ends
        cpy #EX_WORD_MAX
        bcs .bad                ; too long for a command
        sta ex_word,y
        iny
        inx
        bne .word_letter        ; the next
.word_taken
        sty ex_word_len
        lda #0                  ; a ! after it?
        sta ex_bang
        lda cmdline,x
        cmp #PET_EXCLAMATION
        bne .no_bang            ; no
        inc ex_bang             ; yes
        inx
.no_bang
        jsr skip_spaces         ; (spaces)
        stx ex_argument         ; the argument starts here
        lda #<ex_command_table
        sta table_ptr
        lda #>ex_command_table
        sta table_ptr+1
        ; compare the word with each entry's name in turn
.next_entry
        ldy #0
        lda (table_ptr),y
        beq .bad                ; the end of the table: not a command
        ; compare letter by letter
.compare
        lda (table_ptr),y
        beq .name_end           ; the end of the entry's name
        cpy ex_word_len
        bcs .skip_entry         ; the word is shorter: not this one
        cmp ex_word,y
        bne .skip_entry         ; another letter: not this one
        iny
        bne .compare            ; the next letter
.name_end
        cpy ex_word_len
        bne .skip_entry         ; the word is longer: not this one
        iny                     ; this one: push its routine's address less 1,
        lda (table_ptr),y       ; so that the rts goes there
        sta .routine_low
        iny
        lda (table_ptr),y
        pha
        lda .routine_low
        pha
        rts                     ; go to the routine
.skip_entry
        ldy #0
        ; find the end of the entry's name
.skip_char
        lda (table_ptr),y
        beq .skipped            ; found
        iny
        bne .skip_char          ; the next
.skipped
        iny                     ; past the 0 and the address
        iny
        iny
        tya
        clc
        adc table_ptr
        sta table_ptr
        bcc .next_entry         ; no carry into the high byte: compare
        inc table_ptr+1
        bne .next_entry         ; compare (always taken)
.bad    ldx #<m_not_a_command
        ldy #>m_not_a_command
        jmp message_set         ; "not an editor command" (returning from there)

; :N - go to line line_no (counted from 0).
!zone ex_goto
ex_goto lda line_no
        sta motion_line
        lda line_no+1
        sta motion_line+1
        jsr motion_to_line      ; (onto its first non-blank)
        jmp apply_motion        ; move the cursor there (returning from there)

!zone ex_handlers
; :w - write the file; :w name - write the text to another file
; (replacing it), the current file stays.
ex_write
        ldx ex_argument
        lda cmdline,x
        bne .other_file         ; a name was given
        jsr write_current       ; :w
        bcs .done               ; that failed (the message is set)
        jmp read_free_blocks    ; the disk has fewer free blocks now (returning from there)
.other_file
        jsr parse_file_spec     ; the name
        bcs .done               ; not a usable name (the message is set)
        jsr name_clear          ; its name for OPEN:
        lda #DOS_REPLACE
        jsr name_add            ; "@" (replace it),
        ldy #0
        ; the prefix, character by character
.prefix_char
        cpy typed_prefix_len
        beq .prefix_added       ; all of it
        lda typed_prefix,y
        jsr name_add            ; add the character
        iny
        bne .prefix_char        ; the next
.prefix_added
        lda #PET_COLON
        jsr name_add            ; ":",
        ldy #0
        ; the name, character by character
.name_char
        cpy typed_name_len
        beq .name_added         ; all of it
        lda typed_name,y
        jsr name_add            ; add the character
        iny
        bne .name_char          ; the next
.name_added
        ldx #<s_seq_write
        ldy #>s_seq_write
        jsr name_add_string     ; and ",s,w" (a SEQ file, to write)
        jsr write_seq           ; write the text to it
        bcs .done               ; that failed (the message is set)
        lda #0                  ; '"name" written'
        sta message_len
        lda #PET_QUOTE
        jsr message_add_char    ; '"'
        ldy #0
        ; the name, character by character
.message_char
        cpy typed_name_len
        beq .message_name_added ; all of it
        lda typed_name,y
        jsr message_add_char    ; add the character
        iny
        bne .message_char       ; the next
.message_name_added
        lda #PET_QUOTE
        jsr message_add_char    ; '"'
        ldx #<m_written
        ldy #>m_written
        jsr message_add         ; " written"
        jmp read_free_blocks    ; the disk has fewer free blocks now (returning from there)
.done   rts                     ; (the other ex commands here end at it too)

; :wq - write the file and quit.
ex_write_quit
        jsr write_current       ; write it
        bcs .done               ; that failed: stay
        jmp quit_editor         ; quit (returning from there)

; :x (and ZZ) - write the file if it has changes, and quit.
ex_exit lda modified
        beq .quit               ; no changes to write
        jsr write_current       ; write it
        bcs .done               ; that failed: stay
.quit   jmp quit_editor         ; quit (returning from there)

; :q - quit, if there are no changes to write; :q! - quit anyway.
ex_quit lda ex_bang
        bne .quit_anyway        ; :q!
        lda modified
        bne refuse_unsaved      ; changes not written: refuse
.quit_anyway
        jmp quit_editor         ; quit (returning from there)

; Refuse: the text has changes that are not written.
refuse_unsaved
        ldx #<m_no_write_since_change
        ldy #>m_no_write_since_change
        jmp message_set         ; "no write since last change (add !)" (returning from there)

; :e - show the file's details; :e! - read the file again, dropping the
; changes; :e name - edit another file (:e! name: dropping the changes).
ex_edit_command
        ldx ex_argument
        lda cmdline,x
        bne .name_given         ; a name was given
        lda ex_bang
        bne ex_revert           ; :e!
        jmp show_file_info      ; :e (returning from there)
.name_given
        lda ex_bang
        bne .switch             ; :e! name: changes or not
        lda modified
        bne refuse_unsaved      ; changes not written: refuse
.switch jmp ex_edit_file        ; (returning from there)

; :e! - throw the cache away and build it again from the SEQ file.
ex_revert
        jsr reu_discard         ; the records waiting in the REU belong to the old cache
        lda #0                  ; nothing to undo
        sta undo_valid
        jsr build_cache         ; build it again
        bcs .failed             ; that failed
        jmp session_ready       ; ready (returning from there)
.failed jmp start_screen_after_error ; back to the file prompt, with the message

; :e name - switch to another file. If it cannot be opened, the file
; before is opened again, and the message about the failure kept.
ex_edit_file
        jsr parse_file_spec     ; the name
        bcs .done               ; not a usable name (the message is set)
        jsr line_buf_commit     ; this file's changes all go to its cache
        jsr undo_commit         ; (the undo state too)
        jsr sync_all            ; (the cache brought up to date)
        bcs .done               ; that failed: stay (the message is set)
        jsr close_rel           ; close its cache
        jsr save_file_spec      ; keep its name
        jsr use_typed_spec      ; the new file
        jsr open_session        ; open it
        bcc .done               ; opened
        ldx #MESSAGE_MAX-1
        ; it failed: keep the message, byte by byte
.save_message
        lda message_buf,x
        sta saved_message,x
        dex
        bpl .save_message       ; the byte before
        lda message_len
        sta saved_message_len
        jsr restore_file_spec   ; the file before
        jsr open_session        ; open it again
        bcc .reopened           ; opened
        jmp start_screen_after_error ; that failed too: back to the file prompt
.reopened
        ldx #MESSAGE_MAX-1
        ; the message about the failure comes back, byte by byte
.restore_message
        lda saved_message,x
        sta message_buf,x
        dex
        bpl .restore_message    ; the byte before
        lda saved_message_len
        sta message_len
        rts

; :@ and :@command - disk commands are sent with no file open: the cache
; is brought up to date and closed (the changes stay in it, as after
; :q), then the command goes to the drive, and the file prompt comes
; back with the drive's status. Refused if the cache cannot be written.
!zone ex_disk_command
ex_disk_command
        jsr line_buf_commit     ; the changes all go to the cache
        jsr undo_commit         ; (the undo state too)
        jsr sync_all            ; (the cache brought up to date)
        bcs .done               ; that failed: stay (the error shows, the file is open)
        jsr close_rel           ; close the cache
        jsr send_disk_command   ; send the command
        jmp start_screen_after_error ; the file prompt, with the drive's status
.done   rts

; Send the disk command in cmdline from ex_argument on (none: just read
; the status), then show the drive's status. Called with no file of ours
; open.
!zone send_disk_command
send_disk_command
.tries          = 10            ; a drive busy after a reset is asked this many times,
.jiffies_apart  = 30            ; half a second apart
.tries_left     = scratch7      ; asks still to make
        jsr open_command_channel ; is there a drive?
        bcs .done               ; no (the message is set)
        ldy ex_argument
        lda cmdline,y
        beq .read_status        ; no command: just the status
        ldx #LF_CMD
        jsr KERNAL_CHKOUT       ; ROM: send to the command channel
        bcs .read_status        ; not possible
        ; send the command, byte by byte
.send_byte
        lda cmdline,y
        beq .sent               ; all of it
        jsr KERNAL_CHROUT       ; ROM: send the byte
        iny
        bne .send_byte          ; the next
.sent   jsr KERNAL_CLRCHN       ; ROM: back to the screen
.read_status
        lda #.tries
        sta .tries_left
        ; ask for the status until the drive answers (or the tries run out)
.ask    jsr read_drive_status   ; does it answer?
        bcc .answered           ; yes
        lda JIFFY_LOW           ; no: wait a while
        adc #.jiffies_apart-1   ; (the carry adds the 1)
        ; wait until the jiffy clock gets there
.wait   cmp JIFFY_LOW
        bne .wait               ; not yet
        dec .tries_left
        bne .ask                ; ask again
.answered
        jmp message_drive_status ; show the status (returning from there)
.done   rts

; Quit: the line being edited and the undo state go to the cache, the
; index is packed if editing left it loose, the cache is brought up to
; date, and we go back to BASIC. If the cache
; cannot be written, we stay and say so; a second quit leaves anyway.
!zone quit_editor
quit_editor
        lda have_file
        beq .leave              ; no file open: just leave
        jsr line_buf_commit     ; all changes to the cache
        jsr undo_commit         ; (the undo state too)
        jsr pack_if_loose       ; the index packed again, if editing loosened it
        jsr sync_all            ; (the cache brought up to date)
        bcc .leave              ; written: leave
        lda quit_sync_failed    ; it failed:
        bne .leave              ; the second time, leave anyway
        inc quit_sync_failed    ; the first time, stay
        ldx #<m_cache_not_saved
        ldy #>m_cache_not_saved
        jmp message_add         ; " - cache not saved, quit again" (returning from there)
.leave  jmp exit_to_basic       ; (it does not return)

;----------------------------------------------------------------------
; :s/pattern/text/ and :%s/pattern/text/ (with g after it: every match
; in a line, else the first). X is at the delimiter (any character but
; a letter). An empty pattern is the last search's.
!zone ex_substitute
ex_substitute
        lda cmdline,x
        bne .has_delimiter      ; something follows the s
        jmp .bad                ; nothing: not a command
.has_delimiter
        jsr is_letter           ; a letter?
        bcc .delimiter_ok       ; no: a delimiter
        jmp .bad                ; a letter cannot be one
.delimiter_ok
        lda cmdline,x
        sta substitute_delimiter
        inx
        ldy #0
        ; take the pattern, up to the delimiter (or the end of the line)
.pattern_char
        lda cmdline,x
        beq .pattern_taken      ; the end of the line
        cmp substitute_delimiter
        beq .pattern_end        ; the delimiter
        cpy #SEARCH_MAX
        bcc .pattern_room       ; there is room
        jmp .bad                ; too long
.pattern_room
        sta substitute_pattern,y
        iny
        inx
        bne .pattern_char       ; the next
.pattern_end
        inx                     ; past the delimiter
.pattern_taken
        sty substitute_pattern_len
        ldy #0
        ; take the replacement, up to the delimiter (or the end)
.replacement_char
        lda cmdline,x
        beq .replacement_taken  ; the end of the line
        cmp substitute_delimiter
        beq .replacement_end    ; the delimiter
        cpy #SEARCH_MAX
        bcs .bad                ; too long
        sta replacement,y
        iny
        inx
        bne .replacement_char   ; the next
.replacement_end
        inx                     ; past the delimiter
.replacement_taken
        sty replacement_len
        lda #0                  ; g after it?
        sta substitute_every
        lda cmdline,x
        cmp #KEY_G
        bne .flags_taken        ; no
        inc substitute_every    ; yes: every match in a line
.flags_taken
        lda substitute_pattern_len
        beq .use_last_pattern   ; no pattern: the last search's
        sta search_len          ; it is the search pattern from now on (for n)
        tay
        dey
        ; copy it, the last byte first
.copy_pattern
        lda substitute_pattern,y
        sta search_pattern,y
        dey
        bpl .copy_pattern       ; the byte before
.use_last_pattern
        lda search_len
        bne .have_pattern       ; there is one
        ldx #<m_no_pattern
        ldy #>m_no_pattern
        jmp message_set         ; "no previous pattern" (returning from there)
.have_pattern
        lda substitute_all_lines
        bne .every_line         ; :%s
        jsr begin_line_change   ; :s: a change to the cursor's line (for undo)
        jsr substitute_in_line  ; substitute in it
        php                     ; (keeping the result)
        jsr change_end          ; done
        plp
        bcs .done               ; the line got too long (the message is set)
        lda substitutions
        beq .none               ; no match
        lda #0
        sta redraw_from         ; redraw the whole screen
        ldx #<LINE_BUF
        stx rec_ptr
        ldx #>LINE_BUF
        stx rec_ptr+1
        jsr first_non_blank     ; the cursor onto the line's first non-blank
        sta cursor_col
        sta want_col
.done   rts
.none   jmp pattern_not_found   ; "pattern not found: ..." (returning from there)
.bad    ldx #<m_not_a_command
        ldy #>m_not_a_command
        jmp message_set         ; "not an editor command" (returning from there)
.every_line
        lda #0                  ; from the first line; no substitutions yet
        sta line_no
        sta line_no+1
        sta substitutions_total
        sta substitutions_total+1
        sta substituted_lines
        sta substituted_lines+1
        sta file_line
        sta file_line+1
        lda total_lines         ; one change over all of the lines (for undo)
        sta line_count
        lda total_lines+1
        sta line_count+1
        jsr change_begin        ; (begun)
        ; substitute in one line after another
.next_line
        lda file_line
        cmp total_lines
        lda file_line+1
        sbc total_lines+1
        bcs .all_done           ; past the last line: all done
        jsr KERNAL_STOP         ; ROM: is RUN/STOP held down?
        beq .interrupted        ; yes: stop
        lda file_line
        sta line_no
        lda file_line+1
        sta line_no+1
        jsr line_buf_load       ; load the line
        jsr substitute_in_line  ; substitute in it
        bcs .all_done           ; it got too long: stop (the message is set)
        lda substitutions
        beq .line_done          ; no match in it
        lda #1                  ; it changed
        sta line_buf_dirty
        clc                     ; count the substitutions,
        lda substitutions_total
        adc substitutions
        sta substitutions_total
        bcc .count_line         ; no carry into the high byte
        inc substitutions_total+1
.count_line
        inc substituted_lines   ; the line,
        bne .note_line          ; no carry into the high byte
        inc substituted_lines+1
.note_line
        lda file_line           ; and note it: the cursor goes there
        sta last_substituted_line
        lda file_line+1
        sta last_substituted_line+1
.line_done
        inc file_line           ; on to the next line
        bne .next_line          ; (no carry into the high byte)
        inc file_line+1
        jmp .next_line          ; (with the carry)
.interrupted
        ldx #<m_interrupted
        ldy #>m_interrupted
        jsr message_set         ; "interrupted"
.all_done
        jsr change_end          ; the change is complete
        lda #0
        sta redraw_from         ; redraw the whole screen
        lda substituted_lines
        ora substituted_lines+1
        bne .some_found         ; substituted in some lines
        lda message_len
        bne .finish             ; none: keep the message there is
        jmp pattern_not_found   ; or say so (returning from there)
.some_found
        lda last_substituted_line ; the cursor to the last line changed
        sta cursor_line
        lda last_substituted_line+1
        sta cursor_line+1
        lda message_len
        bne .finish             ; keep the message there is
        lda substitutions_total ; else "12 substitutions on 5 lines"
        sta number
        lda substitutions_total+1
        sta number+1
        jsr message_add_number  ; (the substitutions)
        ldx #<m_substitutions
        ldy #>m_substitutions
        jsr message_add         ; " substitutions on "
        lda substituted_lines
        sta number
        lda substituted_lines+1
        sta number+1
        jsr message_add_number  ; (the lines)
        ldx #<m_lines
        ldy #>m_lines
        jsr message_add         ; " lines"
.finish rts

; Substitute in LINE_BUF: the new line is built in WORK_LINE_BUF, then
; copied back if it changed. substitutions = the number made. Returns
; with carry set, and a message, if the line would get too long.
!zone substitute_in_line
substitute_in_line
.from = scratch3                ; where the try started in LINE_BUF (then where it goes on)
.new_at = scratch4              ; where the new line was then
        lda #0
        sta substitutions
        ldx #0                  ; X: in LINE_BUF
        ldy #0                  ; Y: in the new line
        ; go along the line, one match or character at a time
.next   cpx LINE_BUF+IMAGE_LEN
        bcs .line_done          ; the end of the line
        lda substitute_every
        bne .try                ; g: try for a match everywhere
        lda substitutions
        bne .copy               ; no g: after the first match, just copy
.try    txa                     ; does the pattern fit before the end?
        clc
        adc search_len
        bcs .copy               ; no
        cmp LINE_BUF+IMAGE_LEN
        beq .compare            ; just
        bcs .copy               ; no
.compare
        stx .from
        sty .new_at
        ldy #0
        ; does the pattern match here? compare byte by byte
.match_byte
        lda LINE_BUF+IMAGE_TEXT,x
        cmp search_pattern,y
        bne .no_match           ; no
        inx
        iny
        cpy search_len
        bne .match_byte         ; the next
        stx .from               ; it matches: go on after it
        ldy .new_at
        ldx #0
        ; put the replacement into the new line, byte by byte
.put_byte
        cpx replacement_len
        beq .replaced           ; all of it
        cpy #LINE_MAX
        bcs .too_long           ; the line would be too long
        lda replacement,x
        sta WORK_LINE_BUF+IMAGE_TEXT,y
        iny
        inx
        bne .put_byte           ; the next
.replaced
        ldx .from
        inc substitutions
        jmp .next               ; go on after the match
.no_match
        ldx .from               ; back to where the try started
        ldy .new_at
.copy   cpy #LINE_MAX           ; copy the character as it is
        bcs .too_long           ; the line would be too long
        lda LINE_BUF+IMAGE_TEXT,x
        sta WORK_LINE_BUF+IMAGE_TEXT,y
        iny
        inx
        jmp .next               ; on to the next
.line_done
        lda substitutions
        beq .done               ; no match: the line stays as it is
        lda #1
        sta line_buf_dirty
        sty LINE_BUF+IMAGE_LEN  ; the new line's length
        ldx #0
        ; copy the new line back into LINE_BUF, byte by byte
.copy_back
        cpx LINE_BUF+IMAGE_LEN
        beq .done               ; all of it
        lda WORK_LINE_BUF+IMAGE_TEXT,x
        sta LINE_BUF+IMAGE_TEXT,x
        inx
        bne .copy_back          ; the next
.done   clc                     ; report: done
        rts
.too_long
        ldx #<m_line_too_long
        ldy #>m_line_too_long
        jsr message_set         ; "line too long"
        sec                     ; report: too long
        rts

;======================================================================
; Searching
;======================================================================
; Search from search_line, search_col in direction search_dir for the
; next match of search_pattern (round the end of the text, if need be):
; motion_line, motion_col. Returns with carry set, and a message, if
; there is none, or if RUN/STOP stopped the search.
!zone search_once
search_once
        lda #0
        sta search_wrapped
        lda search_line         ; start in the search's line
        sta line_no
        sta file_line
        lda search_line+1
        sta line_no+1
        sta file_line+1
        jsr line_ptr_tmp        ; find it
        lda search_dir
        beq .forward            ; forward
        jmp .backward           ; backward
.forward
        ldx search_col          ; after the cursor in this line
        inx
        stx find_from_col
        jsr find_forward        ; a match there?
        bcc .found_here         ; yes
        ; look in one line after another
.next_line
        inc file_line           ; the next line
        bne .check_end          ; no carry into the high byte
        inc file_line+1
.check_end
        lda file_line           ; past the last line?
        cmp total_lines
        lda file_line+1
        sbc total_lines+1
        bcc .look               ; no
        lda #0                  ; yes: round to the first line
        sta file_line
        sta file_line+1
        lda #1
        sta search_wrapped
.look   jsr KERNAL_STOP         ; ROM: is RUN/STOP held down?
        beq .interrupted        ; yes: stop
        lda file_line
        sta line_no
        lda file_line+1
        sta line_no+1
        jsr line_ptr_tmp        ; find the line
        lda #0                  ; from its start
        sta find_from_col
        jsr find_forward        ; a match in it?
        bcc .found              ; yes
        lda file_line           ; no: back at the line we started in?
        cmp search_line
        bne .next_line          ; not yet: on to the next line
        lda file_line+1
        cmp search_line+1
        bne .next_line          ; not yet: on to the next line
        jmp pattern_not_found   ; yes: no match anywhere (returning from there)
        ; found in the line the search started in (backward searches too)
.found_here
        sta motion_col
        lda search_line
        sta motion_line
        lda search_line+1
        sta motion_line+1
        clc                     ; report: found
        rts
.found  sta motion_col          ; a match in this line
        lda file_line
        sta motion_line
        lda file_line+1
        sta motion_line+1
        lda search_wrapped
        beq .found_done         ; it did not go round the end
        ldx #<m_search_hit_bottom ; it did: say so
        ldy #>m_search_hit_bottom
        lda search_dir
        beq .wrap_message       ; (forward: at the bottom)
        ldx #<m_search_hit_top  ; (backward: at the top)
        ldy #>m_search_hit_top
.wrap_message
        jsr message_set         ; "search hit bottom, continuing at top"
.found_done
        clc                     ; report: found
        rts
        ; RUN/STOP stopped the search (backward searches too)
.interrupted
        ldx #<m_interrupted
        ldy #>m_interrupted
        jsr message_set         ; "interrupted"
        sec                     ; report: not found
        rts
.backward
        lda search_col          ; before the cursor in this line
        beq .line_before        ; in column 0: nothing before it
        sec
        sbc #1
        sta find_max_col
        jsr find_backward       ; a match there?
        bcc .found_here         ; yes
        ; look in one line before another
.line_before
        lda file_line           ; before the first line?
        ora file_line+1
        bne .step_back          ; no
        lda total_lines         ; yes: round to the last line
        sta file_line
        lda total_lines+1
        sta file_line+1
        lda #1
        sta search_wrapped
.step_back
        lda file_line           ; the line before
        bne .low_byte           ; no borrow from the high byte
        dec file_line+1
.low_byte
        dec file_line
        jsr KERNAL_STOP         ; ROM: is RUN/STOP held down?
        beq .interrupted        ; yes: stop
        lda file_line
        sta line_no
        lda file_line+1
        sta line_no+1
        jsr line_ptr_tmp        ; find the line
        lda #FIND_ANY_COLUMN    ; anywhere in it
        sta find_max_col
        jsr find_backward       ; a match in it?
        bcc .found              ; yes
        lda file_line           ; no: back at the line we started in?
        cmp search_line
        bne .line_before        ; not yet: on to the line before
        lda file_line+1
        cmp search_line+1
        bne .line_before        ; not yet: on to the line before
        jmp pattern_not_found   ; yes: no match anywhere (returning from there)

; Say "pattern not found: <pattern>". Returns with carry set.
!zone pattern_not_found
pattern_not_found
        ldx #<m_pattern_not_found
        ldy #>m_pattern_not_found
        jsr message_set         ; "pattern not found: "
        ldy #0
        ; the pattern, character by character
.pattern_char
        cpy search_len
        beq .done               ; all of it
        lda search_pattern,y
        jsr message_add_char    ; add the character
        iny
        bne .pattern_char       ; the next
.done   sec
        rts

; The first match of search_pattern in the line at rec_ptr, starting in
; column find_from_col or after it: A = its column. Returns with carry
; set if there is none.
!zone find_forward
find_forward
        ldy #IMAGE_LEN          ; the last column a match can start in:
        lda (rec_ptr),y         ; the line's length less the pattern's
        sec
        sbc search_len
        bcc .none               ; the line is shorter than the pattern
        sta find_last_col
        lda find_from_col
        sta find_col
        ; try one column after another
.try_column
        lda find_col
        cmp find_last_col
        beq .compare            ; the last one
        bcs .none               ; past the last one: no match
.compare
        clc                     ; compare the pattern with the text there,
        adc #IMAGE_TEXT         ; byte by byte
        tay
        ldx #0
        ; compare byte by byte
.compare_byte
        lda (rec_ptr),y
        cmp search_pattern,x
        bne .next_column        ; different: not here
        iny
        inx
        cpx search_len
        bne .compare_byte       ; the next byte
        lda find_col            ; all the same: found
        clc
        rts
.next_column
        inc find_col
        jmp .try_column         ; try the next column
.none   sec
        rts

; The last match of search_pattern in the line at rec_ptr that starts in
; column find_max_col or before it: A = its column. Returns with carry
; set if there is none.
!zone find_backward
find_backward
        ldy #IMAGE_LEN          ; the last column a match can start in:
        lda (rec_ptr),y         ; the line's length less the pattern's
        sec
        sbc search_len
        bcc .none               ; the line is shorter than the pattern
        cmp find_max_col
        bcc .start_set          ; before find_max_col: from there
        lda find_max_col        ; else from find_max_col
.start_set
        sta find_col
        ; try one column before another
.try_column
        lda find_col            ; compare the pattern with the text there,
        clc                     ; byte by byte
        adc #IMAGE_TEXT
        tay
        ldx #0
        ; compare byte by byte
.compare_byte
        lda (rec_ptr),y
        cmp search_pattern,x
        bne .column_before      ; different: not here
        iny
        inx
        cpx search_len
        bne .compare_byte       ; the next byte
        lda find_col            ; all the same: found
        clc
        rts
.column_before
        lda find_col
        beq .none               ; column 0 tried: no match
        dec find_col
        jmp .try_column         ; try the column before
.none   sec
        rts

;======================================================================
; Small helpers for reading the command line
;======================================================================
!zone skip_spaces
; Move X past the spaces in cmdline.
skip_spaces
        lda cmdline,x
        cmp #PET_SPACE
        bne .done               ; not a space: done
        inx
        bne skip_spaces         ; a space: past it, and look at the next
.done   rts

; Is A a letter (small or capital)? Carry set if it is.
!zone is_letter
is_letter
        cmp #PET_LETTER_A
        bcc .no_letter          ; below the small letters
        cmp #PET_LETTER_Z+1
        bcc .yes                ; a small letter
        cmp #PET_CAPITAL_A
        bcc .no_letter          ; between the two
        cmp #PET_CAPITAL_Z+1
        bcc .yes                ; a capital
.no_letter
        clc
        rts
.yes    sec
        rts

; Read the decimal number at cmdline,X into line_no (digits that would
; take it past 65535 are skipped). X ends after the digits.
!zone parse_number
parse_number
.digit = scratch3               ; the digit's value
.value = scratch4               ; the number so far (2 bytes)
        lda #0
        sta line_no
        sta line_no+1
        ; take one digit after another
.next_digit
        lda cmdline,x
        jsr is_digit            ; a digit?
        bcc .done               ; no: the number ends
        and #%00001111          ; its value
        sta .digit
        lda line_no+1
        cmp #>NUMBER_DIGIT_LIMIT
        bcs .skip_digit         ; one more digit could pass 65535: skip it
        lda line_no             ; number * 10: (number * 4 + number) * 2
        sta .value
        lda line_no+1
        sta .value+1
        asl line_no
        rol line_no+1
        asl line_no
        rol line_no+1
        clc
        lda line_no
        adc .value
        sta line_no
        lda line_no+1
        adc .value+1
        sta line_no+1
        asl line_no
        rol line_no+1
        clc                     ; and the digit
        lda line_no
        adc .digit
        sta line_no
        bcc .skip_digit         ; no carry into the high byte
        inc line_no+1
.skip_digit
        inx
        bne .next_digit         ; on to the next character
.done   rts

;======================================================================
; The start screen: the banner, the drive, the last message, the REU,
; and the file prompt.
;======================================================================
!zone start_screen
; Back to the file prompt after an error, keeping the message. This is
; reached from inside commands: the stack is reset, and every file is
; closed.
start_screen_after_error
        ldx basic_stack         ; the stack as it was when we started
        txs
        jsr reu_discard         ; the records waiting in the REU go
        jsr close_all           ; every file closed
        lda #0
        sta have_file
        jmp .show               ; show the screen (with the message)
; The start screen, with no message.
start_screen
        lda #0
        sta message_len
.show
.drive_number_at = SCREEN+10*SCREEN_WIDTH+8 ; after "drive" on row 10
.message_at      = SCREEN+22*SCREEN_WIDTH ; row 22: the last message
.reu_line_at     = SCREEN+12*SCREEN_WIDTH+2 ; row 12: the REU's size
.banner_column   = 2
.banner_lines    = 6
.entry           = scratch2     ; the banner_table entry being shown
        jsr cache_init          ; no records in the memory cache
        lda #0
        sta have_file
        sta quit_sync_failed
        jsr screen_init         ; a clear screen
        lda #.banner_column
        sta print_col
        ldx #0
        ; show the banner's lines: each entry is a row and a text
.next_banner_line
        stx .entry
        lda banner_table,x
        sta print_row
        ldy banner_table+2,x
        lda banner_table+1,x
        tax
        jsr print_at            ; show the line
        ldx .entry              ; on to the next entry, 3 bytes on
        inx
        inx
        inx
        cpx #.banner_lines*3
        bne .next_banner_line   ; more lines
        lda device              ; the drive's number, after "drive"
        sta number
        lda #0
        sta number+1
        jsr number_to_text      ; (as text)
        ldy #0
        ; show it digit by digit
.drive_digit
        cpy number_len
        beq .drive_shown        ; all of it
        lda number_text,y
        jsr petscii_to_screen   ; (as a screen code)
        sta .drive_number_at,y
        iny
        bne .drive_digit        ; the next
.drive_shown
        ldy #0
        ; show the last message, character by character
.message_char
        cpy message_len
        beq .message_shown      ; all of it
        lda message_buf,y
        jsr petscii_to_screen   ; (as a screen code)
        sta .message_at,y
        iny
        bne .message_char       ; the next
.message_shown
        ldx #<s_no_reu          ; then the REU's line, made in the message
        ldy #>s_no_reu          ; (free again now):
        jsr message_set         ; "no reu",
        lda reu_needs_reload
        beq .reu_known          ; or (when the REU code is gone)
        ldx #<s_reu_needs_reload
        ldy #>s_reu_needs_reload
        jsr message_set         ; "reu found: load vi64 again to use it",
.reu_known
        lda reu_on
        beq .reu_line_made      ; or (with an REU)
        jsr reu_banner_via_table ; "reu 512k: ..."
.reu_line_made
        ldy #0
        ; show it, character by character
.reu_char
        cpy message_len
        beq .reu_shown          ; all of it
        lda message_buf,y
        jsr petscii_to_screen   ; (as a screen code)
        sta .reu_line_at,y
        iny
        bne .reu_char           ; the next
.reu_shown
        lda #0                  ; the message is used up
        sta message_len
        ldx #<prompt_file
        ldy #>prompt_file
        jsr cmdline_read        ; "file: " and a name
        bcs .quit               ; cancelled: quit
        lda cmdline_len
        beq .quit               ; nothing typed: quit
        ldx #0
        jsr skip_spaces         ; (leading spaces)
        lda cmdline,x
        cmp #PET_AT
        bne .not_at             ; not @
        inx                     ; @: a disk command
        jsr skip_spaces         ; (spaces)
        stx ex_argument
        jsr send_disk_command   ; send it
        jmp start_screen_after_error ; and show the screen again, with the status
.not_at cmp #PET_HASH
        bne .file_name          ; not #: a file name
        inx                     ; #n: another drive
        jsr parse_number        ; its number
        lda line_no+1
        bne .bad_drive          ; 256 or more: not a drive
        lda line_no
        cmp #DRIVE_FIRST
        bcc .bad_drive          ; below 8: not a drive
        cmp #DRIVE_LAST+1
        bcs .bad_drive          ; above 30: not a drive
        sta device
        stx ex_argument
        jsr close_all           ; the files of the last drive are closed
        ldx ex_argument
        ; skip the spaces and commas after the number
.skip_separator
        lda cmdline,x
        cmp #PET_SPACE
        beq .separator          ; a space
        cmp #PET_COMMA
        bne .after_drive        ; not a comma either
.separator
        inx
        bne .skip_separator     ; the next
.after_drive
        lda cmdline,x
        bne .file_name          ; a file name follows
        jmp start_screen        ; just the drive: show the screen again
.file_name
        jsr parse_file_spec     ; the file's name
        bcs .again              ; not a usable name (the message is set)
        jsr use_typed_spec      ; it is the current file
        jsr open_session        ; open it
        bcs .again              ; not possible (the message is set)
        jmp main_loop           ; edit it (it does not return)
.again  jmp start_screen_after_error ; the screen again, with the message
.bad_drive
        ldx #<m_bad_drive
        ldy #>m_bad_drive
        jsr message_set         ; "bad drive number"
        jmp start_screen_after_error ; the screen again, with the message
.quit   jmp exit_to_basic       ; (it does not return)

;======================================================================
; Tables
;======================================================================
; The normal mode commands: for each, its key, then the address of its
; routine less 1 (dispatch goes there with an rts). A 0 ends the table.
normal_command_table
        !byte KEY_I             ; i
        !word command_insert-1
        !byte KEY_A             ; a
        !word command_append-1
        !byte KEY_SHIFT_I       ; I
        !word command_insert_at_text-1
        !byte KEY_SHIFT_A       ; A
        !word command_append_at_end-1
        !byte KEY_O             ; o
        !word command_open_below-1
        !byte KEY_SHIFT_O       ; O
        !word command_open_above-1
        !byte KEY_SHIFT_R       ; R
        !word command_replace_mode-1
        !byte KEY_X             ; x
        !word command_delete_char-1
        !byte KEY_SHIFT_X       ; X
        !word command_delete_char_back-1
        !byte KEY_SHIFT_D       ; D
        !word command_delete_to_end-1
        !byte KEY_SHIFT_C       ; C
        !word command_change_to_end-1
        !byte KEY_S             ; s
        !word command_substitute_chars-1
        !byte KEY_SHIFT_S       ; S
        !word command_substitute_lines-1
        !byte KEY_SHIFT_Y       ; Y
        !word command_yank_lines-1
        !byte KEY_D             ; d
        !word command_operator-1
        !byte KEY_C             ; c
        !word command_operator-1
        !byte KEY_Y             ; y
        !word command_operator-1
        !byte KEY_R             ; r
        !word command_replace_char-1
        !byte KEY_POUND         ; the pound key (~)
        !word command_toggle_case-1
        !byte KEY_SHIFT_J       ; J
        !word command_join-1
        !byte KEY_P             ; p
        !word command_put_after-1
        !byte KEY_SHIFT_P       ; P
        !word command_put_before-1
        !byte KEY_U             ; u
        !word command_undo-1
        !byte KEY_CTRL_R        ; CTRL-R
        !word command_redo-1
        !byte PET_PERIOD        ; .
        !word command_repeat-1
        !byte PET_COLON         ; :
        !word command_colon-1
        !byte PET_SLASH         ; /
        !word command_search_forward-1
        !byte PET_QUESTION      ; ?
        !word command_search_back-1
        !byte PET_STAR          ; *
        !word command_search_word-1
        !byte PET_HASH          ; #
        !word command_search_word_back-1
        !byte KEY_SHIFT_Z       ; Z
        !word command_zz-1
        !byte KEY_CTRL_G        ; CTRL-G
        !word command_file_info-1
        !byte KEY_CTRL_L        ; CTRL-L
        !word command_redraw-1
        !byte KEY_CTRL_F        ; CTRL-F
        !word command_page_down-1
        !byte KEY_CTRL_B        ; CTRL-B
        !word command_page_up-1
        !byte KEY_CTRL_D        ; CTRL-D
        !word command_half_page_down-1
        !byte KEY_CTRL_U        ; CTRL-U
        !word command_half_page_up-1
        !byte KEY_CTRL_E        ; CTRL-E
        !word command_scroll_line_down-1
        !byte KEY_CTRL_Y        ; CTRL-Y
        !word command_scroll_line_up-1
        !byte 0                 ; the end of the table

; The motions, in the same form.
motion_table
        !byte KEY_H             ; h
        !word motion_left-1
        !byte KEY_LEFT          ; the left arrow key
        !word motion_left-1
        !byte KEY_DEL           ; DEL
        !word motion_left-1
        !byte KEY_L             ; l
        !word motion_right-1
        !byte KEY_RIGHT         ; the right arrow key
        !word motion_right-1
        !byte PET_SPACE         ; space
        !word motion_right-1
        !byte KEY_J             ; j
        !word motion_down-1
        !byte KEY_DOWN          ; the down arrow key
        !word motion_down-1
        !byte KEY_K             ; k
        !word motion_up-1
        !byte KEY_UP            ; the up arrow key
        !word motion_up-1
        !byte PET_ZERO          ; 0
        !word motion_line_start-1
        !byte KEY_HOME          ; HOME
        !word motion_line_start-1
        !byte KEY_UP_ARROW      ; the up-arrow key (^)
        !word motion_first_non_blank-1
        !byte PET_DOLLAR        ; $
        !word motion_line_end-1
        !byte KEY_W             ; w
        !word motion_word-1
        !byte KEY_SHIFT_W       ; W
        !word motion_big_word-1
        !byte KEY_B             ; b
        !word motion_word_back-1
        !byte KEY_SHIFT_B       ; B
        !word motion_big_word_back-1
        !byte KEY_E             ; e
        !word motion_word_end-1
        !byte KEY_SHIFT_E       ; E
        !word motion_big_word_end-1
        !byte KEY_SHIFT_G       ; G
        !word motion_go_to_line-1
        !byte KEY_G             ; g
        !word motion_gg-1
        !byte KEY_SHIFT_H       ; H
        !word motion_screen_top-1
        !byte KEY_SHIFT_M       ; M
        !word motion_screen_middle-1
        !byte KEY_SHIFT_L       ; L
        !word motion_screen_bottom-1
        !byte PET_PLUS          ; +
        !word motion_next_line_text-1
        !byte KEY_RETURN        ; RETURN
        !word motion_next_line_text-1
        !byte PET_MINUS         ; -
        !word motion_prev_line_text-1
        !byte KEY_F             ; f
        !word motion_find-1
        !byte KEY_SHIFT_F       ; F
        !word motion_find_back-1
        !byte KEY_T             ; t
        !word motion_till-1
        !byte KEY_SHIFT_T       ; T
        !word motion_till_back-1
        !byte PET_SEMICOLON     ; ;
        !word motion_find_again-1
        !byte PET_COMMA         ; ,
        !word motion_find_again_back-1
        !byte KEY_N             ; n
        !word motion_search_next-1
        !byte KEY_SHIFT_N       ; N
        !word motion_search_prev-1
        !byte 0                 ; the end of the table

; The ex commands: for each, its name, a 0, then the address of its
; routine less 1. A 0 name ends the table.
ex_command_table
        !pet "w", 0             ; :w
        !word ex_write-1
        !pet "write", 0         ; :write
        !word ex_write-1
        !pet "wq", 0            ; :wq
        !word ex_write_quit-1
        !pet "x", 0             ; :x
        !word ex_exit-1
        !pet "xit", 0           ; :xit
        !word ex_exit-1
        !pet "q", 0             ; :q
        !word ex_quit-1
        !pet "quit", 0          ; :quit
        !word ex_quit-1
        !pet "e", 0             ; :e
        !word ex_edit_command-1
        !pet "edit", 0          ; :edit
        !word ex_edit_command-1
        !byte 0                 ; the end of the table

;======================================================================
; Texts (PETSCII)
;======================================================================
vi64_magic      !pet "vi64"     ; the start of every vi64 cache's header
s_rel           !pet ",l,", 0   ; OPEN: a REL file (the record length follows)
s_seq_read      !pet ",s,r", 0  ; OPEN: a SEQ file, to read
s_seq_write     !pet ",s,w", 0  ; OPEN: a SEQ file, to write
prompt_colon    !pet ":", 0     ; the command line's prompts
prompt_slash    !pet "/", 0
prompt_question !pet "?", 0
prompt_file     !pet "file: ", 0
; The start screen's lines: the row, then the text's address.
banner_table    !byte 2, <s_banner, >s_banner, 3, <s_banner_2, >s_banner_2
                !byte 6, <s_help_1, >s_help_1, 7, <s_help_2, >s_help_2
                !byte 8, <s_help_3, >s_help_3, 10, <s_drive, >s_drive
s_banner        !pet "vi64 v1 - vi for the c64", 0
s_banner_2      !pet "seq files edited through a rel cache", 0
s_help_1        !pet "enter a file name, e.g.  readme", 0
s_help_2        !pet "or with a path:  3:readme  //dir/:x", 0
s_help_3        !pet "#9 name  drive 9   @i  disk command", 0
s_drive         !pet "drive", 0
empty_record    !byte 0, 0      ; the record of a line that has none yet: no flags, empty
; messages
m_insert        !pet "-- insert --", 0
m_replace       !pet "-- replace --", 0
m_no_device     !pet "device not present", 0
m_io_error      !pet "i/o error", 0
m_rel_full      !pet "rel file full", 0
m_yank_too_big  !pet "yank too big for the register", 0
m_bad_name      !pet "bad file name", 0
m_bad_drive     !pet "bad drive number", 0
m_opening       !pet "opening...", 0
m_building      !pet "building cache...", 0
m_reading       !pet "reading ", 0
m_writing       !pet "writing...", 0
m_packing       !pet "packing the index...", 0
m_foreign       !pet " is not a vi64 cache", 0
m_clash         !pet " belongs to another file", 0
m_unclean       !pet " [unclean cache]", 0
m_lines         !pet " lines", 0
m_modified      !pet " [modified]", 0
m_too_big       !pet "file too large", 0
m_written       !pet " written", 0
m_line_too_long !pet "line too long", 0
m_too_many_lines !pet "too many lines", 0
m_register_empty !pet "nothing in register", 0
m_oldest_change !pet "already at oldest change", 0
m_newest_change !pet "already at newest change", 0
m_fewer_lines   !pet " fewer lines", 0
m_more_lines    !pet " more lines", 0
m_lines_yanked  !pet " lines yanked", 0
m_no_lines      !pet "--no lines in buffer--", 0
m_no_pattern    !pet "no previous pattern", 0
m_pattern_not_found !pet "pattern not found: ", 0
m_search_hit_bottom !pet "search hit bottom, continuing at top", 0
m_search_hit_top !pet "search hit top, continuing at bottom", 0
m_interrupted   !pet "interrupted", 0
m_not_a_command !pet "not an editor command", 0
m_no_write_since_change !pet "no write since last change (add !)", 0
m_cache_not_saved !pet " - cache not saved, quit again", 0
m_substitutions !pet " substitutions on ", 0
m_dash_line     !pet " - line ", 0
; the header
s_ram           !pet "ram ", 0
s_free          !pet " free  ", 0
; the start screen's REU line
s_no_reu        !pet "no reu", 0
s_reu_needs_reload !pet "reu found: load vi64 again to use it", 0
reu_magic_copy  !pet "reu1"     ; what the REU code starts with, when it is in place
zero_byte       !byte 0         ; the byte the REU fills the rest of a record with

;======================================================================
; Variables. They are not part of the program file: they start where
; the program ends, and are cleared at the start.
;======================================================================
program_end
; Buffers in low RAM that BASIC and the KERNAL do not use for disk work:
; the cassette buffer ($033c-$03fb), $02a7-$02ff, and BASIC's input
; buffer (BASIC is switched out while vi64 runs).
CASSETTE_BUFFER = $033c
FREE_LOW_RAM    = $02a7
BASIC_INPUT_BUFFER = $0200
zero_page_save  = CASSETTE_BUFFER-ZP_SAVE_START ; zero page $02-$8f, kept while vi64 runs
name_buf        = zero_page_save+ZP_SAVE_END ; 48 bytes: a name for OPEN, or a command
cmdline_prompt  = FREE_LOW_RAM  ; 40 bytes: the command line's prompt
saved_message   = cmdline_prompt+MESSAGE_MAX ; 40 bytes: a message kept by :e
ex_word         = saved_message+MESSAGE_MAX ; 8 bytes: an ex command's name
cmdline         = BASIC_INPUT_BUFFER ; CMDLINE_MAX+2 bytes: the command line

variables_start = program_end
basic_stack     = variables_start ; the stack pointer BASIC called us with
saved_cpu_port  = basic_stack+1 ; what we change, to put back at the end:
saved_vic_memory = saved_cpu_port+1
saved_key_repeat = saved_vic_memory+1
saved_nmi_vector = saved_key_repeat+1 ; (2 bytes)
device          = saved_nmi_vector+2 ; the drive's device number
files_open      = device+1      ; which channels are open (OPEN_ bits)
have_file       = files_open+1  ; a file is open for editing
io_error        = have_file+1   ; a drive error happened while writing
quit_sync_failed = io_error+1   ; quitting could not save the cache (once)
draw_row_no     = quit_sync_failed+1 ; the screen row being drawn
char_under_cursor = draw_row_no+1 ; the screen code the cursor blinks over
pushed_back_key = char_under_cursor+1 ; a key taken and put back
literal_value   = pushed_back_key+1 ; CTRL-V: the code typed so far
literal_digits  = literal_value+1 ; CTRL-V: its digits so far
key_queue_len   = literal_digits+1 ; keys in key_queue
key_queue_pos   = key_queue_len+1 ; the next of them to take
dot_keys_len    = key_queue_pos+1 ; the keys recorded of this command
dot_repeat_len  = dot_keys_len+1 ; '.': the keys of the last change,
dot_repeat_count = dot_repeat_len+1 ; its count (2 bytes),
dot_repeat_has_count = dot_repeat_count+2 ; whether it had one
drive_status_len = dot_repeat_has_count+1 ; the drive's last message: its length,
drive_error     = drive_status_len+1 ; and its number
name_len        = drive_error+1 ; the length of the name in name_buf
number_len      = name_len+1    ; the length of number_text
file_prefix_len = number_len+1  ; the lengths of the names below
file_name_len   = file_prefix_len+1
cache_name_len  = file_name_len+1
typed_prefix_len = cache_name_len+1
typed_name_len  = typed_prefix_len+1
saved_prefix_len = typed_name_len+1
saved_name_len  = saved_prefix_len+1
cmdline_len     = saved_name_len+1 ; the command line's length,
cmdline_prompt_len = cmdline_len+1 ; and its prompt's
ex_word_len     = cmdline_prompt_len+1 ; an ex command: its name's length,
ex_bang         = ex_word_len+1 ; a ! after it,
ex_argument     = ex_bang+1     ; where its argument starts in cmdline
search_len      = ex_argument+1 ; the length of search_pattern
last_search_dir = search_len+1  ; the direction of the last / or ?
search_dir      = last_search_dir+1 ; the direction of this search
search_count    = search_dir+1  ; matches still to find
search_line     = search_count+1 ; where a search starts: line (2 bytes),
search_col      = search_line+2 ; and column
find_from_col   = search_col+1  ; find_forward: the first column to try
find_max_col    = find_from_col+1 ; find_backward: the last column to try
find_col        = find_max_col+1 ; the column being tried
find_last_col   = find_col+1    ; the last column a match can start in
search_wrapped  = find_last_col+1 ; the search went round the end of the text
yank_type       = search_wrapped+1 ; what the register holds (YANK_ values),
yank_used       = yank_type+1   ; how many of its bytes are used (2 bytes),
yank_count      = yank_used+2   ; how many lines or characters (2 bytes)
yank_ptr        = yank_count+2  ; a place in the register (2 bytes)
undo_ptr        = yank_ptr+2    ; undo: a place in the undo list (2 bytes),
undo_left       = undo_ptr+2    ; and the entries left (2 bytes)
words_left      = undo_left+2   ; word motions: words still to go
find_type       = words_left+1  ; f, F, t, T: FIND_ value of this one,
last_find_type  = find_type+1   ; and of the last one (for ; and ,),
last_find_char  = last_find_type+1 ; and its character,
have_last_find  = last_find_char+1 ; there was one
operator_count  = have_last_find+1 ; the count before an operator (2 bytes),
operator_has_count = operator_count+2 ; whether there was one
motion_key      = operator_has_count+1 ; the operator's motion key
range_lines     = motion_key+1  ; the lines an operator acts on (2 bytes)
new_line_flags  = range_lines+2 ; the flags a new line gets
free_line       = new_line_flags+1 ; free_range_records: the line (2 bytes),
free_lines_left = free_line+2   ; and the lines left (2 bytes)
replace_with    = free_lines_left+2 ; r: the character
join_left       = replace_with+1 ; J: the joins still to do
put_before      = join_left+1   ; P (not p)
put_total       = put_before+1  ; p, P: the lines put (2 bytes),
put_at_line     = put_total+2   ; where they go (2 bytes),
put_line        = put_at_line+2 ; the line being put (2 bytes),
put_copies_left = put_line+2    ; copies still to put (2 bytes),
put_column      = put_copies_left+2 ; where characters go
insert_times    = put_column+1  ; insert mode: how often the text goes in,
insert_repeat_prefix = insert_times+1 ; a key typed before each copy (0: none),
insert_len      = insert_repeat_prefix+1 ; the keys kept in insert_text,
insert_repeatable = insert_len+1 ; they can be typed again
have_pending    = insert_repeatable+1 ; reading a SEQ file: a byte is left over
pending_byte    = have_pending+1 ; from a long line, that byte,
pending_ended_file = pending_byte+1 ; it was the file's last
import_done     = pending_ended_file+1 ; the whole file is read
import_len      = import_done+1 ; the line's length,
import_flags    = import_len+1  ; and flags
written_bytes   = import_flags+1 ; writing a SEQ file: the bytes (3 bytes)
substitute_delimiter = written_bytes+3 ; :s: the delimiter,
substitute_pattern_len = substitute_delimiter+1 ; the pattern's length,
replacement_len = substitute_pattern_len+1 ; the replacement's,
substitute_every = replacement_len+1 ; g: every match in a line,
substitutions   = substitute_every+1 ; the substitutions in this line,
substitute_all_lines = substitutions+1 ; :%s: all lines,
substitutions_total = substitute_all_lines+1 ; the substitutions in all (2 bytes),
substituted_lines = substitutions_total+2 ; the lines changed (2 bytes),
last_substituted_line = substituted_lines+2 ; the last of them (2 bytes)
saved_message_len = last_substituted_line+2 ; the length of saved_message
lines_message   = saved_message_len+1 ; "3 fewer lines": the text (2 bytes)
yank_failed     = lines_message+2 ; the lines did not fit into the register
first_moved_rec = yank_failed+1 ; sync: the first free stack record that changed (2 bytes)
page_no         = first_moved_rec+2 ; a record's place in its chain (2 bytes, from 0)
chain_list      = page_no+2     ; the chain's list (at its leading 0; 2 bytes)
chain_len       = chain_list+2  ; the chain's records, or how many it may have (2 bytes)
index_chain_len = chain_len+2   ; the records of the index's chain (2 bytes),
free_chain_len  = index_chain_len+2 ; and of the free stack's (2 bytes)
chain_lengths   = index_chain_len ; (CHAIN_INDEX and CHAIN_FREE pick one)
entry_number    = free_chain_len+2 ; an index entry's number (2 bytes)
dirty_rec       = entry_number+2 ; index_rec_of_entry: the record (from 0) (2 bytes)
free_dirty      = dirty_rec+2   ; the lowest free stack entry changed (2 bytes)
sync_failed     = free_dirty+2  ; the last sync failed (not tried again until a change)
percent_lines   = sync_failed+1 ; ram_percent was worked out for this many lines (2 bytes)
ram_percent     = percent_lines+2 ; the share of the line index used, in percent
percent_acc     = ram_percent+1 ; working it out (3 bytes)
reu_on          = percent_acc+3 ; an REU is used
reu_half_banks  = reu_on+1      ; half the REU's 64K banks
read_bank_mask  = reu_half_banks+1 ; the read cache's banks: masked by this
write_slots     = read_bank_mask+1 ; the write cache's slots (2 bytes)
slot_remainder  = write_slots+2 ; write_slot_address: the remainder (2 bytes),
slot_dividend   = slot_remainder+2 ; and the record number divided (2 bytes)
queue_bank      = slot_dividend+2 ; the queue's bank
read_cache_epoch = queue_bank+1 ; the read cache's tag for this file
queue_head      = read_cache_epoch+1 ; the queue: its oldest entry (2 bytes),
queue_tail      = queue_head+2  ; where the next goes (2 bytes),
queue_count     = queue_tail+2  ; its entries (2 bytes),
queue_index     = queue_count+2 ; an entry (2 bytes)
header_dirty    = queue_index+2 ; the header waits to be written (once the queue is empty)
drain_failed    = header_dirty+1 ; a write from the REU failed: no more until a sync
disk_high_water = drain_failed+1 ; the records up to here exist on disk (2 bytes)
write_bypass    = disk_high_water+2 ; while the cache is built: writes go straight to disk
quick_writes    = write_bypass+1 ; while the cache is built: the drive is not asked after each new record
last_key_time   = quick_writes+1 ; the jiffy clock at the last key
pausing         = last_key_time+1 ; no key for a while: background work may run
dma_c64_address = pausing+1     ; reu_transfer: the C64 address (2 bytes),
dma_reu_address = dma_c64_address+2 ; the REU address (3 bytes),
dma_length      = dma_reu_address+3 ; how many bytes (2 bytes),
dma_fixed       = dma_length+2  ; the address control
dma_byte        = dma_fixed+1   ; a byte moved by reu_detect
slot_tag        = dma_byte+1    ; a slot's tag (2 bytes)
cache_base      = slot_tag+2    ; the record cache: its first page,
cache_slots     = cache_base+1  ; and how many slots
reu_needs_reload = cache_slots+1 ; there is an REU, but its code is gone
colon_sync_failed = reu_needs_reload+1 ; : could not bring the cache up to date (once)
cache_tag_low   = colon_sync_failed+1 ; the record cache: each slot's record (low bytes),
cache_tag_high  = cache_tag_low+MAX_SLOTS ; (high bytes),
cache_order     = cache_tag_high+MAX_SLOTS ; the slots, the most recently used first
row_addr_low    = cache_order+MAX_SLOTS ; each screen row's address (low bytes),
row_addr_high   = row_addr_low+SCREEN_ROWS ; (high bytes)
file_prefix     = row_addr_high+SCREEN_ROWS ; the file: its prefix,
file_name       = file_prefix+PREFIX_MAX ; its name,
cache_name      = file_name+FILE_NAME_MAX ; its cache's name
typed_prefix    = cache_name+FILE_NAME_MAX ; a file spec typed: its prefix,
typed_name      = typed_prefix+PREFIX_MAX ; and name
saved_prefix    = typed_name+FILE_NAME_MAX ; :e: the file before: its prefix,
saved_name      = saved_prefix+PREFIX_MAX ; and name
dot_repeat_keys = saved_name+FILE_NAME_MAX ; the keys of the last change (for '.')
insert_text     = dot_repeat_keys+DOT_KEYS_MAX ; the keys typed in insert mode
variables_end   = insert_text+INSERT_MAX

; Small variables and buffers from LOW_VARIABLES up to LINE_INDEX.
; They are not cleared at the start: free_state is set before the
; header is first drawn, and the rest are set before use.
low_variables   = LOW_VARIABLES
status_used     = low_variables ; the status row: how wide the message or mode is
header_len      = status_used+1 ; the header: its text's length,
header_end_col  = header_len+1  ; where it ends,
header_left_limit = header_end_col+1 ; and where the left side must stop
idle_routine    = header_left_limit+1 ; idle_run: the routine to call (2 bytes)
free_state      = idle_routine+2 ; what free_blocks holds (FREE_ values),
free_blocks     = free_state+1  ; the free blocks (2 bytes),
free_read_time  = free_blocks+2 ; the jiffy clock when they were read (3 bytes)
last_line_char  = free_read_time+3 ; the first character of the directory's last line
raw_record      = last_line_char+1 ; RECORD_LEN bytes: a record as the REL file holds it
reu_record      = raw_record+RECORD_LEN ; RECORD_LEN bytes: a record on its way from the REU to the disk
header_rec      = reu_record+RECORD_LEN ; the header record being written
find_page       = header_rec+HEADER_END ; index_find: the index record found (2 bytes),
find_first      = find_page+2   ; the first line it holds (2 bytes),
find_end        = find_first+2  ; (the first line after a record; 2 bytes)
find_valid      = find_end+2    ; find_page and find_first may start a search
list_gap        = find_valid+1  ; list entries to open or close (2 bytes)
piece_left      = list_gap+2    ; lines still to share out (2 bytes)
delete_left     = piece_left+2  ; counts_delete: lines still to take out (2 bytes),
delete_offset   = delete_left+2 ; the first one's place in its record,
first_empty     = delete_offset+1 ; the first record emptied (2 bytes),
empties         = first_empty+2 ; and how many (2 bytes)
index_holes     = empties+2     ; some index list entries have no record yet
page_entries    = index_holes+1 ; sync: the entries of the record being written,
page_bytes      = page_entries+1 ; and their bytes
chain_left      = page_bytes+1  ; the free stack's entries for the records to come (2 bytes)
chain_counts    = chain_left+2  ; read_chain: keep the records' counts (the index)
cache_dirty     = chain_counts+1 ; MAX_SLOTS bytes: the slot's line waits to be written
sync_may_stop   = cache_dirty+MAX_SLOTS ; a waiting key stops sync (in the background)
written_slot    = sync_may_stop+1 ; slot_write_back: the slot
pack_changed    = written_slot+1 ; index_pack: a record has changed,
pack_count      = pack_changed+1 ; and the lines for the one being seen to
search_pattern  = pack_count+1  ; the pattern searched for,
substitute_pattern = search_pattern+SEARCH_MAX+1 ; :s: its pattern,
replacement     = substitute_pattern+SEARCH_MAX+1 ; and replacement
low_variables_end = replacement+SEARCH_MAX+1

; Buffers in the unused end of the line index's area (the index never
; goes past INDEX_END). They are not cleared at the start; none needs it.
high_buffers    = INDEX_END
dos_command     = high_buffers  ; 48 bytes: a command for the drive
drive_status    = dos_command+48 ; 40 bytes: the drive's last message
message_buf     = drive_status+40 ; MESSAGE_MAX bytes: the status message
number_text     = message_buf+MESSAGE_MAX ; 6 bytes: a number as text
ruler_buf       = number_text+6 ; 16 bytes: "line,col" for the status row
header_buf      = ruler_buf+16  ; 28 bytes: the header's text (left side: 5+7+16 characters)
dot_keys        = header_buf+28 ; DOT_KEYS_MAX bytes: the keys of this command (for '.')
key_queue       = dot_keys+DOT_KEYS_MAX ; KEY_QUEUE_MAX bytes: keys to take before the keyboard's
high_buffers_end = key_queue+KEY_QUEUE_MAX
