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
; Normal mode: the main loop, the commands typed in normal mode, the
; motions, the operators (d, c, y, <, >), and insert mode.
;======================================================================
; The main loop: show the text, take a key, carry out the command.
!zone main_loop
main_loop
        lda #MODE_NORMAL
        sta mode
        jsr fix_cursor          ; keep the cursor in the text and on the screen
        jsr flush_changes       ; changes only in memory go to the cache on disk
        jsr refresh             ; redraw what changed
        jsr cursor_to_text      ; the cursor on its character
        jsr get_key             ; wait for a key
        jsr normal_cmd          ; carry out the command it starts
        jmp main_loop           ; and on to the next

; Back in normal mode: with an REU, everything that is only in memory
; goes into its write cache (no disk access). Without an REU nothing is
; written now: that waits until the user pauses (ram_idle), or until a
; command needs the cache on disk up to date (sync_all). After a drive
; error it is not tried again until the next change.
!zone flush_changes
flush_changes
        lda reu_on
        beq .done               ; no REU: later
        lda need_sync
        beq .done               ; nothing to write
        lda sync_failed
        bne .done               ; it failed last time: not again until a change
        jsr sync                ; into the REU
        bcc .done               ; done
        lda #1                  ; failed: do not try again for now
        sta sync_failed
.done   rts

; Without an REU, while the user pauses: one step of writing what is
; only in memory to the cache on disk, with a reversed "*" in the top
; left corner meanwhile (idle_run redraws the header after it). In
; normal mode the line being edited goes into the cache first; then the
; lines waiting in the cache are written, one per step; then the rest
; (sync, which stops for a key).
!zone ram_idle
ram_idle
        lda #SCREEN_STAR | SCREEN_REVERSE ; the reversed "*"
        sta HEADER_LINE
        lda mode
        cmp #MODE_NORMAL
        bne .waiting_line       ; not in normal mode: lines only
        lda line_buf_dirty
        beq .waiting_line       ; the line being edited is in the cache
        jmp line_buf_commit     ; it goes there now (returning from there)
.waiting_line
        ldx cache_slots
        dex
        ; look for a line waiting in the cache, from the last slot to the first
.look   lda cache_dirty,x
        bne .write_line         ; this one waits
        dex
        bpl .look               ; more slots to look at
        lda mode
        cmp #MODE_NORMAL
        bne .done               ; not in normal mode: no more
        lda #1                  ; the rest, stopping for a key
        sta sync_may_stop
        jsr sync                ; (written, or stopped)
        lda #0
        sta sync_may_stop
        bcc .done               ; written (or stopped)
        lda #1                  ; failed: do not try again for now
        sta sync_failed
.done   rts
.write_line
        jsr slot_write_back     ; write it
        bcs .refused            ; the drive refused it
        rts                     ; written
.refused
        lda #1                  ; not again until a change
        sta sync_failed
        rts

; Is there anything for ram_idle to do? (The result is zero if not, for
; a branch.) After a failed write, nothing until the next change.
!zone ram_idle_work
ram_idle_work
        lda sync_failed
        beq ram_waiting         ; the last writes worked
        lda #0                  ; they failed: nothing until the next change
        rts
; Is anything waiting in memory to be written? (The result is zero if
; not, for a branch.)
ram_waiting
        lda need_sync
        ora line_buf_dirty
        bne .done               ; yes
        ldx cache_slots
        dex
        ; look for a line waiting in the cache
.look   lda cache_dirty,x
        bne .done               ; one waits
        dex
        bpl .look               ; more slots to look at
        lda #0                  ; nothing
.done   rts

; Keep the cursor inside the text and its line, and the screen on the
; cursor: scroll when it is only a little off the screen, else put it in
; the middle.
!zone fix_cursor
fix_cursor
.lines_off   = scratch3         ; how far the cursor is above the screen
.bottom_line = scratch3         ; the line on the bottom text row (2 bytes)
.lines_below = scratch5         ; how far the cursor is below the screen
.last_top    = scratch3         ; the last line that can be on the top row (2 bytes)
        lda cursor_line         ; past the last line?
        cmp total_lines
        lda cursor_line+1
        sbc total_lines+1
        bcc .line_ok            ; no
        sec                     ; yes: on the last line
        lda total_lines
        sbc #1
        sta cursor_line
        lda total_lines+1
        sbc #0
        sta cursor_line+1
.line_ok
        lda line_buf_valid      ; is the cursor's line in LINE_BUF?
        beq .load_line          ; no line there
        lda line_buf_line
        cmp cursor_line
        bne .load_line          ; another line
        lda line_buf_line+1
        cmp cursor_line+1
        beq .line_loaded        ; yes
.load_line
        lda cursor_line
        sta line_no
        lda cursor_line+1
        sta line_no+1
        jsr line_buf_load       ; load it
.line_loaded
        lda LINE_BUF+IMAGE_LEN  ; the last column the cursor may be on:
        ldx mode
        bne .have_limit         ; when typing text, just past the end of the line
        cmp #0
        beq .have_limit         ; on an empty line, column 0
        sec                     ; in normal mode, on the last character
        sbc #1
.have_limit
        cmp cursor_col
        bcs .column_ok          ; the cursor is not past it
        sta cursor_col          ; it is: put it there
.column_ok
        lda cursor_line         ; is the cursor above the screen?
        cmp top_line
        lda cursor_line+1
        sbc top_line+1
        bcs .not_above          ; no
        sec                     ; yes: by how much?
        lda top_line
        sbc cursor_line
        sta .lines_off
        lda top_line+1
        sbc cursor_line+1
        bne .centre             ; by far: centre it
        lda .lines_off
        cmp #SCROLL_LIMIT
        bcs .centre             ; by far: centre it
        lda cursor_line         ; a little: scroll so it is on the top row
        sta top_line
        lda cursor_line+1
        sta top_line+1
        jmp .redraw             ; and redraw
.not_above
        clc                     ; is it below the screen?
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
        bcs .columns            ; no: the screen is right for it
        sec                     ; yes: by how much?
        lda cursor_line
        sbc .bottom_line
        sta .lines_below
        lda cursor_line+1
        sbc .bottom_line+1
        bne .centre             ; by far: centre it
        lda .lines_below
        cmp #SCROLL_LIMIT
        bcs .centre             ; by far: centre it
        sec                     ; a little: scroll so it is on the bottom row
        lda cursor_line
        sbc #TEXT_ROWS-1
        sta top_line
        lda cursor_line+1
        sbc #0
        sta top_line+1
        jmp .redraw             ; and redraw
.centre sec                     ; the cursor's line in the middle row
        lda cursor_line
        sbc #(TEXT_ROWS-1)/2
        sta top_line
        lda cursor_line+1
        sbc #0
        sta top_line+1
        bcs .no_empty_rows      ; (not above the first line)
        lda #0
        sta top_line
        sta top_line+1
.no_empty_rows
        sec                     ; but no empty rows below the end of the text
        lda total_lines
        sbc #TEXT_ROWS
        sta .last_top
        lda total_lines+1
        sbc #0
        sta .last_top+1
        bcc .redraw             ; the text is shorter than the screen
        lda .last_top
        cmp top_line
        lda .last_top+1
        sbc top_line+1
        bcs .redraw             ; no empty rows
        lda .last_top           ; there would be: the last line on the bottom row
        sta top_line
        lda .last_top+1
        sta top_line+1
.redraw lda #0                  ; the screen moved: redraw all of it
        sta redraw_from
.columns
        lda cursor_col          ; is the cursor's column on the screen?
        cmp left_col
        bcc .set_columns        ; no: left of it
        sec
        sbc left_col
        cmp #SCREEN_WIDTH
        bcc .done               ; yes
.set_columns
        lda cursor_col          ; the first column to show:
        cmp #SCREEN_WIDTH
        bcc .first_screen       ; the cursor is in the first screen width: column 0
        sec                     ; else half a screen left of the cursor
        sbc #SCREEN_WIDTH/2
        jmp .set_left           ; set it
.first_screen
        lda #0
.set_left
        cmp left_col
        beq .done               ; the same as before
        sta left_col
        lda #0                  ; changed: redraw all of the screen
        sta redraw_from
.done   rts

;======================================================================
; Normal mode commands
;======================================================================
; Carry out the normal mode command that starts with key A: a count
; (digits) may come first; then a motion moves the cursor, other keys
; are looked up in normal_command_table. A command that changes the
; text is remembered for '.'.
!zone normal_cmd
normal_cmd
        sta command_key
        lda #0
        sta message_len         ; the last message goes
        sta typed_count         ; no count yet
        sta typed_count+1
        sta has_count
        sta did_change
        sta recording
        lda command_key
        ; take the digits of a count, key by key
.next_digit
        jsr is_count_digit      ; does the key go on with a count?
        bcc .command            ; no: it is the command
        jsr add_count_digit     ; yes: add it to the count
        jsr get_key             ; and take the next key
        jmp .next_digit         ; is it a digit too?
.command
        sta command_key
        sta dot_keys            ; record the command's keys for '.',
        lda #1                  ; from this one on
        sta dot_keys_len
        sta recording
        jsr set_times           ; the count, or 1
        lda #0
        sta for_operator
        lda command_key
        jsr is_motion           ; is it a motion?
        bcs .other              ; no
        lda command_key
        jsr do_motion           ; yes: where does it go?
        bcs .finish             ; nowhere: it failed
        jsr apply_motion        ; move the cursor there
        jmp .finish             ; done
.other  lda #<normal_command_table ; look the key up in the commands
        sta table_ptr
        lda #>normal_command_table
        sta table_ptr+1
        lda command_key
        jsr dispatch            ; and carry it out
.finish lda #0                  ; no more keys to record
        sta recording
        lda did_change
        beq .done               ; the text did not change: not for '.'
        ldx dot_keys_len        ; it did: remember the command for '.'
        stx dot_repeat_len
        dex
        ; copy its keys, the last first
.copy_key
        lda dot_keys,x
        sta dot_repeat_keys,x
        dex
        bpl .copy_key           ; the one before
        lda typed_count         ; and its count
        sta dot_repeat_count
        lda typed_count+1
        sta dot_repeat_count+1
        lda has_count
        sta dot_repeat_has_count
.done   rts

; Does key A go on with a count (1 to 9, or 0 after another digit)?
; Carry set if it does.
!zone is_count_digit
is_count_digit
        cmp #PET_ZERO+1
        bcc .zero               ; below "1": is it "0"?
        cmp #PET_NINE+1
        bcs .not_digit          ; above "9"
        sec                     ; 1 to 9: yes
        rts
.zero   cmp #PET_ZERO
        bne .not_digit          ; not a digit
        ldx has_count
        beq .not_digit          ; "0" with no count before it: a motion
        sec                     ; "0" after digits: yes
        rts
.not_digit
        clc
        rts

; The count becomes count * 10 + the digit A (at most COUNT_MAX).
!zone add_count_digit
add_count_digit
.digit = scratch3               ; the digit's value
.count = scratch4               ; the count so far (2 bytes)
        and #%00001111          ; the digit's value
        sta .digit
        lda #1
        sta has_count
        lda typed_count+1       ; would one more digit take it past COUNT_MAX?
        cmp #>(COUNT_MAX+1)/10
        bcc .add                ; no
        bne .limit              ; yes
        lda typed_count
        cmp #<(COUNT_MAX+1)/10
        bcc .add                ; no
.limit  lda #<COUNT_MAX         ; yes: the count stops at COUNT_MAX
        sta typed_count
        lda #>COUNT_MAX
        sta typed_count+1
        rts
.add    lda typed_count         ; count * 10: (count * 4 + count) * 2
        sta .count
        lda typed_count+1
        sta .count+1
        asl typed_count
        rol typed_count+1
        asl typed_count
        rol typed_count+1
        clc
        lda typed_count
        adc .count
        sta typed_count
        lda typed_count+1
        adc .count+1
        sta typed_count+1
        asl typed_count
        rol typed_count+1
        clc                     ; and the digit
        lda typed_count
        adc .digit
        sta typed_count
        bcc .done               ; no carry into the high byte
        inc typed_count+1
.done   rts

; times = the count, or 1 if there is none; times_byte = the same, at
; most 255.
!zone set_times
set_times
        lda typed_count
        sta times
        lda typed_count+1
        sta times+1
        ora times
        bne .times_set          ; a count was typed
        lda #1                  ; none: 1
        sta times
.times_set
        lda times+1
        beq .small              ; under 256
        lda #255                ; 256 or more: 255
        sta times_byte
        rts
.small  lda times
        sta times_byte
        rts

; Look key A up in the table at table_ptr (entries of the key, then the
; address of its routine less 1; a 0 ends the table) and go to its
; routine, which returns to our caller. Returns with carry set if the
; key is not in the table.
!zone dispatch
dispatch
.key          = scratch0        ; the key looked for
.routine_low  = scratch1        ; the low byte of its routine's address
        sta .key
        ldy #0
        ; compare the key with each entry's in turn
.next_entry
        lda (table_ptr),y
        beq .not_found          ; the end of the table
        cmp .key
        beq .found              ; this one
        iny                     ; on to the next entry, 3 bytes on
        iny
        iny
        bne .next_entry         ; (always taken)
.not_found
        sec                     ; report: not in the table
        rts
.found  iny                     ; push its routine's address less 1,
        lda (table_ptr),y       ; so that the rts goes there
        sta .routine_low
        iny
        lda (table_ptr),y
        pha
        lda .routine_low
        pha
        clc                     ; (with the carry clear)
        rts                     ; go to the routine

; Is key A a motion? Carry clear if it is.
!zone is_motion
is_motion
.key = scratch0                 ; the key
        sta .key
        ldy #0
        ; compare it with each motion's key in turn
.next_entry
        lda motion_table,y
        beq .not_motion         ; the end of the table: not a motion
        cmp .key
        beq .yes                ; this one
        iny                     ; on to the next entry, 3 bytes on
        iny
        iny
        bne .next_entry         ; (always taken)
.not_motion
        sec
        rts
.yes    clc
        rts

; Run the motion of key A from the cursor: where it ends goes into
; motion_line, motion_col and motion_type. Returns with carry set if
; the motion fails.
!zone do_motion
do_motion
        pha                     ; (keeping the key)
        lda cursor_line         ; it starts at the cursor
        sta motion_line
        lda cursor_line+1
        sta motion_line+1
        lda cursor_col
        sta motion_col
        lda #0
        sta motion_type
        lda #<motion_table
        sta table_ptr
        lda #>motion_table
        sta table_ptr+1
        pla
        jmp dispatch            ; run it (returning from there)

; Move the cursor to where the motion ended, and set the column j and k
; keep to.
!zone apply_motion
apply_motion
        lda motion_line
        sta cursor_line
        lda motion_line+1
        sta cursor_line+1
        lda motion_col
        sta cursor_col
        lda motion_type
        and #MOTION_KEEPS_WANTCOL
        bne .done               ; j and k keep the column they had
        lda motion_col          ; others set it
        sta want_col
        lda motion_type
        and #MOTION_WANTS_EOL
        beq .done               ; to the cursor's column
        lda #WANTCOL_END_OF_LINE ; $: to the end of every line
        sta want_col
.done   rts

;======================================================================
; Motions. Each works out where the cursor would go: motion_line,
; motion_col, and motion_type (linewise, inclusive ...). It returns with
; carry set if the motion is not possible.
;======================================================================
; h (and the left arrow, DEL): count columns left.
!zone motion_left
motion_left
        lda cursor_col
        beq .fail               ; in column 0 already
        sec
        sbc times_byte
        bcs .column_set         ; still in the line
        lda #0                  ; past its start: column 0
.column_set
        sta motion_col
        clc
        rts
.fail   sec
        rts

; l (and the right arrow, space): count columns right.
!zone motion_right
motion_right
.limit = scratch3               ; the last column it may go to
        lda LINE_BUF+IMAGE_LEN
        beq .fail               ; an empty line
        ldx for_operator
        bne .limit_set          ; for an operator: just past the last character
        sec                     ; else onto the last character
        sbc #1
.limit_set
        sta .limit
        lda cursor_col
        cmp .limit
        bcs .fail               ; there already
        clc
        adc times_byte
        bcs .at_limit           ; past column 255: as far as possible
        cmp .limit
        bcc .column_set         ; within the line
.at_limit
        lda .limit              ; past it: as far as possible
.column_set
        sta motion_col
        clc
        rts
.fail   sec
        rts

; j (and the down arrow): count lines down; k (and the up arrow): count
; lines up. The column is the one the cursor wants (want_col).
!zone motion_up_down
motion_down
        clc
        lda cursor_line
        adc times
        sta motion_line
        lda cursor_line+1
        adc times+1
        sta motion_line+1
        jsr clamp_motion_line   ; not past the last line
        jmp motion_vertical_end ; finish
motion_up
        sec
        lda cursor_line
        sbc times
        sta motion_line
        lda cursor_line+1
        sbc times+1
        sta motion_line+1
        bcs motion_vertical_end ; not above the first line: finish
        lda #0                  ; above it: the first line
        sta motion_line
        sta motion_line+1
motion_vertical_end
        lda motion_line         ; did the line change?
        cmp cursor_line
        bne .moved              ; yes
        lda motion_line+1
        cmp cursor_line+1
        beq .fail               ; no: at the first or last line already
.moved  lda want_col
        sta motion_col
        lda #MOTION_LINEWISE|MOTION_KEEPS_WANTCOL
        sta motion_type
        clc
        rts
.fail   sec
        rts

; Keep motion_line within the text: not past the last line.
!zone clamp_motion_line
clamp_motion_line
        lda motion_line
        cmp total_lines
        lda motion_line+1
        sbc total_lines+1
        bcc .done               ; within the text
        sec                     ; past it: the last line
        lda total_lines
        sbc #1
        sta motion_line
        lda total_lines+1
        sbc #0
        sta motion_line+1
.done   rts

; 0: the start of the line.
!zone motion_line_start
motion_line_start
        lda #0
        sta motion_col
        clc
        rts

; ^: the line's first character that is not a blank.
!zone motion_first_non_blank
motion_first_non_blank
        lda #<LINE_BUF
        sta rec_ptr
        lda #>LINE_BUF
        sta rec_ptr+1
        jsr first_non_blank     ; which column is it?
        sta motion_col
        clc
        rts

; $: the end of the line (with a count, of the line count-1 lines down).
!zone motion_line_end
motion_line_end
        clc                     ; the line: cursor_line + count - 1
        lda cursor_line
        adc times
        sta motion_line
        lda cursor_line+1
        adc times+1
        sta motion_line+1
        lda motion_line
        bne .low_byte           ; no borrow from the high byte
        dec motion_line+1
.low_byte
        dec motion_line
        jsr clamp_motion_line   ; not past the last line
        lda motion_line
        sta line_no
        lda motion_line+1
        sta line_no+1
        jsr line_len            ; how long is it?
        beq .column_set         ; empty: column 0
        sec                     ; else its last character
        sbc #1
.column_set
        sta motion_col
        lda #MOTION_INCLUSIVE|MOTION_WANTS_EOL
        sta motion_type
        clc
        rts

; G: go to line count (without a count, the last line), onto its first
; character that is not a blank; linewise.
!zone motion_go_to_line
motion_go_to_line
        lda has_count
        beq .last_line          ; no count: the last line
        sec                     ; line count (counted from 1)
        lda typed_count
        sbc #1
        sta motion_line
        lda typed_count+1
        sbc #0
        sta motion_line+1
        jmp motion_to_line      ; go there
.last_line
        sec
        lda total_lines
        sbc #1
        sta motion_line
        lda total_lines+1
        sbc #0
        sta motion_line+1
; Go to line motion_line (kept within the text).
motion_to_line
        jsr clamp_motion_line   ; not past the last line
; Go to line motion_line, onto its first character that is not a blank;
; linewise.
motion_line_text_start
        lda motion_line
        sta line_no
        lda motion_line+1
        sta line_no+1
        jsr line_ptr            ; find the line
        jsr first_non_blank     ; which column is its first non-blank?
        sta motion_col
        lda #MOTION_LINEWISE
        sta motion_type
        clc
        rts

; gg: go to line count (without a count, the first line).
!zone motion_gg
motion_gg
        jsr get_key             ; the second key
        cmp #KEY_G
        bne .fail               ; not g: no such command
        lda #0                  ; the first line,
        sta motion_line
        sta motion_line+1
        lda has_count
        beq motion_to_line      ; without a count: go there
        sec                     ; with one: line count (counted from 1)
        lda typed_count
        sbc #1
        sta motion_line
        lda typed_count+1
        sbc #0
        sta motion_line+1
        jmp motion_to_line      ; go there
.fail   sec
        rts

; A = how many text rows show lines of the text (fewer than TEXT_ROWS
; near the end of a short text).
!zone visible_rows
visible_rows
.rows = scratch3                ; the lines from the top line to the end
        sec
        lda total_lines
        sbc top_line
        sta .rows
        lda total_lines+1
        sbc top_line+1
        bne .all_rows           ; hundreds: all the rows
        lda .rows
        cmp #TEXT_ROWS
        bcc .done               ; fewer than the screen holds: that many
.all_rows
        lda #TEXT_ROWS
.done   rts

; H: the line on the top text row (with a count, count-1 rows down), L:
; the line on the bottom row (with a count, count-1 rows up), M: the line
; in the middle of the rows shown; each onto its first non-blank.
!zone motion_screen_rows
motion_screen_top
.rows = scratch4                ; the text rows showing lines
        jsr visible_rows        ; how many rows show lines?
        sta .rows
        ldx times_byte          ; the row: count-1,
        dex
        txa
        cmp .rows
        bcc motion_to_screen_row ; on the screen: go there
        ldx .rows               ; past the last row shown: that row
        dex
        txa
; Go to the line on text row A (from 0), onto its first non-blank.
motion_to_screen_row
        clc                     ; that row's line: top_line + A
        adc top_line
        sta motion_line
        lda top_line+1
        adc #0
        sta motion_line+1
        jmp motion_to_line      ; go there
motion_screen_bottom
.up_by = scratch5               ; how many rows up from the bottom
        jsr visible_rows        ; how many rows show lines?
        sta .rows
        ldx times_byte          ; count-1 rows up,
        dex
        txa
        cmp .rows
        bcc .up_by_set          ; that is on the screen
        ldx .rows               ; past the top: up to the top row
        dex
        txa
.up_by_set
        sta .up_by
        ldx .rows               ; the row: the last row shown, less that
        dex
        txa
        sec
        sbc .up_by
        jmp motion_to_screen_row ; go there
motion_screen_middle
        jsr visible_rows        ; how many rows show lines?
        sec                     ; the middle one of them
        sbc #1
        lsr
        jmp motion_to_screen_row ; go there

; + (and RETURN): count lines down, - : count lines up; each onto the
; line's first non-blank.
!zone motion_next_line_text
motion_next_line_text
        clc
        lda cursor_line
        adc times
        sta motion_line
        lda cursor_line+1
        adc times+1
        sta motion_line+1
        jsr clamp_motion_line   ; not past the last line
        lda motion_line         ; did the line change?
        cmp cursor_line
        beq .check_high         ; maybe not
        jmp motion_line_text_start ; yes: onto its first non-blank
.check_high
        lda motion_line+1
        cmp cursor_line+1
        beq .fail               ; no: on the last line already
        jmp motion_line_text_start ; yes: onto its first non-blank
.fail   sec
        rts
motion_prev_line_text
        sec
        lda cursor_line
        sbc times
        sta motion_line
        lda cursor_line+1
        sbc times+1
        sta motion_line+1
        bcs .line_set           ; not above the first line
        lda #0                  ; above it: the first line
        sta motion_line
        sta motion_line+1
.line_set
        lda motion_line         ; did the line change?
        cmp cursor_line
        beq .check_high_up      ; maybe not
        jmp motion_line_text_start ; yes: onto its first non-blank
.check_high_up
        lda motion_line+1
        cmp cursor_line+1
        beq .fail_up            ; no: on the first line already
        jmp motion_line_text_start ; yes: onto its first non-blank
.fail_up
        sec
        rts

; f, F, t, T: find a character in the line (the next key says which);
; ; and , find the last one again, the same way or the other way.
!zone motion_find_zone
motion_find
        lda #FIND_ON
        beq motion_find_key     ; (always taken)
motion_find_back
        lda #FIND_ON_BACK
        bne motion_find_key     ; (always taken)
motion_till
        lda #FIND_BEFORE
        bne motion_find_key     ; (always taken)
motion_till_back
        lda #FIND_BEFORE_BACK
motion_find_key
        sta find_type
        jsr get_key             ; the character to find
        cmp #KEY_ESC
        beq .fail               ; ESC: none
        cmp #KEY_CTRL_V
        bne .have_char          ; an ordinary character
        jsr get_literal         ; CTRL-V: any character, typed as its code
.have_char
        sta last_find_char      ; kept for ; and ,
        lda find_type
        sta last_find_type
        lda #1
        sta have_last_find
        jmp find_char           ; find it (returning from there)
motion_find_again
        lda have_last_find
        beq .fail               ; there was no f, F, t or T yet
        lda last_find_type      ; the same way
        sta find_type
        jmp find_char           ; find it (returning from there)
motion_find_again_back
        lda have_last_find
        beq .fail               ; there was no f, F, t or T yet
        lda last_find_type      ; the other way
        eor #FIND_BACKWARD
        sta find_type
        jmp find_char           ; find it (returning from there)
.fail   sec
        rts

; Find the count'th last_find_char in the cursor's line, as find_type
; says.
!zone find_char
find_char
.left = scratch4                ; how many more to find
        lda times_byte
        sta .left
        ldx cursor_col
        lda find_type
        and #FIND_BACKWARD
        bne .backward           ; F or T
        ; forward: look at one column after another
.forward
        inx
        cpx LINE_BUF+IMAGE_LEN
        bcs .fail               ; the end of the line: not found
        lda LINE_BUF+IMAGE_TEXT,x
        cmp last_find_char
        bne .forward            ; not this one: on
        dec .left
        bne .forward            ; one found, more to find: on
        lda find_type
        cmp #FIND_BEFORE
        bne .forward_found      ; f: onto it
        dex                     ; t: just before it
.forward_found
        stx motion_col
        lda #MOTION_INCLUSIVE
        sta motion_type
        clc
        rts
        ; backward: look at one column before another
.backward
        txa
        beq .fail               ; the start of the line: not found
        dex
        lda LINE_BUF+IMAGE_TEXT,x
        cmp last_find_char
        bne .backward           ; not this one: on
        dec .left
        bne .backward           ; one found, more to find: on
        lda find_type
        cmp #FIND_BEFORE_BACK
        bne .backward_found     ; F: onto it
        inx                     ; T: just after it
.backward_found
        stx motion_col
        lda #0                  ; (not inclusive)
        sta motion_type
        clc
        rts
.fail   sec
        rts

; n: the last search again, the same way; N: the other way.
!zone motion_search_zone
motion_search_next
        lda last_search_dir
        jmp motion_search       ; search that way
motion_search_prev
        lda last_search_dir
        eor #SEARCH_REVERSE
; Search for the count'th match of the last pattern, in direction A.
motion_search
        sta search_dir
        lda search_len
        bne .have_pattern       ; there is a pattern
        ldx #<m_no_pattern
        ldy #>m_no_pattern
        jsr message_set         ; "no previous pattern"
        sec
        rts
.have_pattern
        lda times_byte          ; this many matches,
        sta search_count
        lda cursor_line         ; from the cursor on
        sta search_line
        lda cursor_line+1
        sta search_line+1
        lda cursor_col
        sta search_col
        ; find one match after another, each from the last
.next_match
        jsr search_once         ; find the next match
        bcs .done               ; none (the message is set)
        lda motion_line         ; the next search starts there
        sta search_line
        lda motion_line+1
        sta search_line+1
        lda motion_col
        sta search_col
        dec search_count
        bne .next_match         ; more to find
        lda #0                  ; (not inclusive)
        sta motion_type
        clc
.done   rts

;----------------------------------------------------------------------
; Word motions. They walk through the text one character at a time with
; a position: pos_line and pos_col, with the line's record at
; pos_line_ptr and its length in pos_line_len.
!zone position
; Start at the cursor.
pos_start
        lda cursor_line
        sta pos_line
        lda cursor_line+1
        sta pos_line+1
        lda cursor_col
        sta pos_col
; Find pos_line's record and length.
pos_load_line
        lda pos_line
        sta line_no
        lda pos_line+1
        sta line_no+1
        jsr line_ptr            ; find its record
        lda rec_ptr
        sta pos_line_ptr
        lda rec_ptr+1
        sta pos_line_ptr+1
        ldy #IMAGE_LEN
        lda (pos_line_ptr),y
        sta pos_line_len
        rts

; A = the class of the character at the position (CLASS_EMPTY_LINE on an
; empty line).
pos_char_class
        lda pos_line_len
        bne .not_empty          ; a line with characters
        lda #CLASS_EMPTY_LINE
        rts
.not_empty
        lda pos_col             ; the character at pos_col
        clc
        adc #IMAGE_TEXT
        tay
        lda (pos_line_ptr),y
; A = the class of character A: a blank, a word character, or another
; (with W, B and E, big_word set, everything but a blank is a word
; character). X and Y are kept.
char_class
        cmp #PET_SPACE
        beq .blank              ; a space
        cmp #PET_SHIFTED_SPACE
        beq .blank              ; a space typed with SHIFT
        pha                     ; (keeping the character)
        lda big_word
        bne .big_word           ; W, B, E: a word character
        pla
        cmp #PET_ZERO
        bcc .other              ; below the digits
        cmp #PET_NINE+1
        bcc .word               ; a digit
        cmp #PET_LETTER_A
        bcc .other              ; between the digits and the letters
        cmp #PET_LETTER_Z+1
        bcc .word               ; a small letter
        cmp #PET_CAPITAL_A_2
        bcc .other              ; between the letters and the capitals
        cmp #PET_CAPITAL_Z_2+1
        bcc .word               ; a capital letter
        cmp #PET_CAPITAL_A
        bcc .other              ; graphics characters
        cmp #PET_CAPITAL_Z+1
        bcc .word               ; a capital letter
.other  lda #CLASS_OTHER
        rts
.big_word
        pla
.word   lda #CLASS_WORD
        rts
.blank  lda #CLASS_BLANK
        rts

; Move the position one character forward, onto the next line after
; the end of a line (pos_crossed is set then). Returns with carry set at
; the end of the text.
pos_forward
.next_line_no = scratch5        ; the next line's number (2 bytes)
        lda #0
        sta pos_crossed
        lda pos_col
        clc
        adc #1
        cmp pos_line_len
        bcs .next_line          ; past the end of the line
        sta pos_col             ; the next character
        clc
        rts
.next_line
        clc                     ; is there a next line?
        lda pos_line
        adc #1
        sta .next_line_no
        lda pos_line+1
        adc #0
        sta .next_line_no+1
        lda .next_line_no
        cmp total_lines
        lda .next_line_no+1
        sbc total_lines+1
        bcs .end_of_text        ; no: the end of the text
        lda .next_line_no       ; yes: its first character
        sta pos_line
        lda .next_line_no+1
        sta pos_line+1
        lda #0
        sta pos_col
        lda #1
        sta pos_crossed
        jsr pos_load_line       ; find its record
        clc
        rts
.end_of_text
        sec
        rts

; Move the position one character back, onto the last character of the
; line before from the start of a line (pos_crossed is set then).
; Returns with carry set at the start of the text.
pos_backward
        lda #0
        sta pos_crossed
        lda pos_col
        beq .line_before        ; at the start of the line
        dec pos_col             ; the character before
        clc
        rts
.line_before
        lda pos_line
        ora pos_line+1
        beq .start_of_text      ; on the first line: the start of the text
        lda pos_line            ; the line before
        bne .low_byte           ; no borrow from the high byte
        dec pos_line+1
.low_byte
        dec pos_line
        jsr pos_load_line       ; find its record
        lda pos_line_len        ; onto its last character
        beq .column_set         ; (column 0 if it is empty)
        sec
        sbc #1
.column_set
        sta pos_col
        lda #1
        sta pos_crossed
        clc
        rts
.start_of_text
        sec
        rts

; The motion ends at the position.
pos_to_motion
        lda pos_line
        sta motion_line
        lda pos_line+1
        sta motion_line+1
        lda pos_col
        sta motion_col
        rts

; w: to the start of the count'th word on; W: the same with words
; separated by blanks only.
!zone motion_word
motion_word
        lda #0
        beq .start              ; (always taken)
motion_big_word
        lda #1
.start  sta big_word
        jsr pos_start           ; from the cursor
        lda times_byte
        sta words_left
        ; one word after another, count times
.next_word
        jsr word_forward_once   ; on to the next word
        bcs .stop               ; the end of the text: stop there
        dec words_left
        bne .next_word          ; more words to go
.stop   jsr pos_to_motion       ; the motion ends there
        lda #0                  ; (not inclusive)
        sta motion_type
        clc
        rts

; Move the position to the start of the next word (an empty line counts
; as a word). Returns with carry set at the end of the text (for an
; operator, the position is then past the end of the last line).
!zone word_forward_once
word_forward_once
        jsr pos_char_class      ; what is the position on?
        sta word_class
        cmp #CLASS_EMPTY_LINE
        beq .off_empty_line     ; an empty line: step off it
        cmp #CLASS_BLANK
        beq .skip_blanks        ; a blank: skip the blanks
        ; in a word: step through it while the characters are of its class
.in_word
        jsr pos_forward         ; one character on
        bcs .end_of_text        ; the end of the text
        lda pos_crossed
        bne .new_line           ; onto the next line: the word ended
        jsr pos_char_class      ; what is there?
        cmp word_class
        beq .in_word            ; still the same class: still in the word
        ; skip blanks until a word starts
.skip_blanks
        jsr pos_char_class      ; what is there?
        cmp #CLASS_BLANK
        bne .found              ; not a blank: the next word starts here
        jsr pos_forward         ; one character on
        bcs .end_of_text        ; the end of the text
        lda pos_crossed
        beq .skip_blanks        ; still the same line: go on skipping
        ; at the start of a new line: is a word there?
.new_line
        jsr pos_char_class      ; what is there?
        cmp #CLASS_EMPTY_LINE
        beq .found              ; an empty line is a word
        cmp #CLASS_BLANK
        beq .skip_blanks        ; blanks: skip them
.found  clc
        rts
.off_empty_line
        jsr pos_forward         ; one character on
        bcs .end_of_text        ; the end of the text
        jmp .new_line           ; at the start of the next line
.end_of_text
        lda for_operator        ; for an operator (dw at the end), up to
        beq .no_operator        ; the end of the last line; else not
        lda pos_line_len
        sta pos_col
.no_operator
        sec
        rts

; e: to the end of the count'th word on; E: the same with words
; separated by blanks only.
!zone motion_word_end
motion_word_end
        lda #0
        beq .start              ; (always taken)
motion_big_word_end
        lda #1
.start  sta big_word
        jsr pos_start           ; from the cursor
        lda times_byte
        sta words_left
        ; one word end after another, count times
.next_word
        jsr word_end_once       ; on to the next word's end
        bcs .stop               ; the end of the text: stop there
        dec words_left
        bne .next_word          ; more words to go
.stop   jsr pos_to_motion       ; the motion ends there
        lda #MOTION_INCLUSIVE
        sta motion_type
        clc
        rts

; Move the position to the end of the next word. Returns with carry set
; at the end of the text.
!zone word_end_once
word_end_once
        jsr pos_forward         ; at least one character on
        bcs .end_of_text        ; the end of the text
        ; skip blanks and empty lines until a word starts
.skip_blanks
        jsr pos_char_class      ; what is there?
        cmp #CLASS_BLANK
        beq .step               ; a blank: skip it
        cmp #CLASS_EMPTY_LINE
        bne .in_word            ; neither: a word starts here
.step   jsr pos_forward         ; one character on
        bcs .end_of_text        ; the end of the text
        jmp .skip_blanks        ; look at the next character
.in_word
        sta word_class
        ; go on while the next character in the line is of the word's class
.next_char
        lda pos_col
        clc
        adc #1
        cmp pos_line_len
        bcs .found              ; the end of the line: the word ends here
        clc                     ; the next character's class
        adc #IMAGE_TEXT
        tay
        lda (pos_line_ptr),y
        jsr char_class          ; (its class)
        cmp word_class
        bne .found              ; another class: the word ends here
        inc pos_col             ; the same: on to it
        jmp .next_char          ; and look at the one after
.found  clc
        rts
.end_of_text
        sec
        rts

; b: back to the start of the count'th word before; B: the same with
; words separated by blanks only.
!zone motion_word_back
motion_word_back
        lda #0
        beq .start              ; (always taken)
motion_big_word_back
        lda #1
.start  sta big_word
        jsr pos_start           ; from the cursor
        lda times_byte
        sta words_left
        ; one word after another, count times
.next_word
        jsr word_back_once      ; back to the word before
        bcs .stop               ; the start of the text: stop there
        dec words_left
        bne .next_word          ; more words to go
.stop   jsr pos_to_motion       ; the motion ends there
        lda #0                  ; (not inclusive)
        sta motion_type
        clc
        rts

; Move the position back to the start of the word before (an empty line
; counts as a word). Returns with carry set at the start of the text.
!zone word_back_once
word_back_once
        jsr pos_backward        ; at least one character back
        bcs .start_of_text      ; the start of the text
        ; skip blanks back until a word ends
.skip_blanks
        jsr pos_char_class      ; what is there?
        cmp #CLASS_EMPTY_LINE
        beq .found              ; an empty line is a word
        cmp #CLASS_BLANK
        bne .in_word            ; not a blank: in a word
        jsr pos_backward        ; one character back
        bcs .start_of_text      ; the start of the text
        jmp .skip_blanks        ; look at the character before
.in_word
        sta word_class
        ; go back while the character before is of the word's class
.char_before
        lda pos_col
        beq .found              ; the start of the line: the word starts here
        tay                     ; the character before: at IMAGE_TEXT + column - 1
        iny
        lda (pos_line_ptr),y
        jsr char_class          ; (its class)
        cmp word_class
        bne .found              ; another class: the word starts here
        dec pos_col             ; the same: back onto it
        jmp .char_before        ; and look at the one before
.found  clc
        rts
.start_of_text
        sec
        rts

;======================================================================
; The operators d, c and y: they act on the text a motion goes over
; (dw, c$, y3j ...), or on whole lines when doubled (dd, cc, yy).
;======================================================================
; d, c or y: take the motion (and a count before it), then act.
!zone command_operator
command_operator
        lda command_key
        sta operator_key
        lda typed_count         ; keep the count typed before the operator
        sta operator_count
        lda typed_count+1
        sta operator_count+1
        lda has_count
        sta operator_has_count
        lda #0                  ; another count may come after it
        sta typed_count
        sta typed_count+1
        sta has_count
        jsr get_key             ; the next key
        ; take the digits of the second count, key by key
.next_digit
        jsr is_count_digit      ; does the key go on with a count?
        bcc .motion_key         ; no: it is the motion
        jsr add_count_digit     ; yes: add it to the count
        jsr get_key             ; and take the next key
        jmp .next_digit         ; is it a digit too?
.motion_key
        sta motion_key
        lda operator_has_count
        beq .count_set          ; no count before the operator: the one after counts
        lda has_count
        beq .first_count        ; only a count before it: that one counts
        jsr multiply_counts     ; both: they multiply (2d3w deletes 6 words)
        jmp .count_set          ; then go on
.first_count
        lda operator_count
        sta typed_count
        lda operator_count+1
        sta typed_count+1
        lda #1
        sta has_count
.count_set
        jsr set_times           ; the count, or 1
        lda motion_key
        cmp operator_key
        beq .whole_lines        ; dd, cc, yy: whole lines
        cmp #KEY_ESC
        beq .done               ; ESC: no command
        lda operator_key
        cmp #KEY_C
        bne .motion             ; not c
        lda motion_key
        cmp #KEY_W
        beq .change_word        ; cw
        cmp #KEY_SHIFT_W
        bne .motion             ; not cW either
.change_word
        jmp change_word         ; cw and cW act like ce and cE
.motion lda motion_key
        jsr is_motion           ; is it a motion?
        bcs .done               ; no: no command
        lda #1                  ; run it for an operator
        sta for_operator
        lda motion_key
        jsr do_motion           ; where does it go?
        lda #0
        sta for_operator        ; (the carry is kept)
        bcs .done               ; nowhere: no command
        lda motion_type
        and #MOTION_LINEWISE
        bne .lines              ; a linewise motion: act on whole lines
        jsr char_range          ; the characters it goes over
        bcs .done               ; none
        jmp operate_on_chars    ; act on them
.lines  lda motion_line         ; the lines from the cursor's to the motion's:
        cmp cursor_line
        lda motion_line+1
        sbc cursor_line+1
        bcs .downward           ; the motion goes down
        lda motion_line         ; it goes up: from its line to the cursor's
        sta range_first
        lda motion_line+1
        sta range_first+1
        lda cursor_line
        sta range_last
        lda cursor_line+1
        sta range_last+1
        jmp operate_on_lines    ; act on them
.downward
        lda cursor_line         ; from the cursor's line to its line
        sta range_first
        lda cursor_line+1
        sta range_first+1
        lda motion_line
        sta range_last
        lda motion_line+1
        sta range_last+1
        jmp operate_on_lines    ; act on them
.whole_lines
        jsr count_lines_range   ; count lines from the cursor's
        jmp operate_on_lines    ; act on them
.done   rts

; The range of count lines from the cursor's: range_first, range_last
; (not past the last line).
!zone count_lines_range
count_lines_range
        lda cursor_line
        sta range_first
        lda cursor_line+1
        sta range_first+1
        clc                     ; the last: cursor_line + count - 1
        lda cursor_line
        adc times
        sta motion_line
        lda cursor_line+1
        adc times+1
        sta motion_line+1
        lda motion_line
        bne .low_byte           ; no borrow from the high byte
        dec motion_line+1
.low_byte
        dec motion_line
        jsr clamp_motion_line   ; not past the last line
        lda motion_line
        sta range_last
        lda motion_line+1
        sta range_last+1
        rts

; The count becomes operator_count times the count (at most COUNT_MAX).
!zone multiply_counts
multiply_counts
.second_count = byte_count      ; (shared counter) the count typed after the operator
        lda typed_count
        sta .second_count
        lda typed_count+1
        sta .second_count+1
        lda #0
        sta typed_count
        sta typed_count+1
        ; add the second count, operator_count times
.add_once
        lda operator_count
        ora operator_count+1
        beq .done               ; added often enough
        clc
        lda typed_count
        adc .second_count
        sta typed_count
        lda typed_count+1
        adc .second_count+1
        sta typed_count+1
        lda #<COUNT_MAX         ; past COUNT_MAX?
        cmp typed_count
        lda #>COUNT_MAX
        sbc typed_count+1
        bcc .limit              ; yes
        lda operator_count      ; one time fewer to add
        bne .low_byte           ; no borrow from the high byte
        dec operator_count+1
.low_byte
        dec operator_count
        jmp .add_once           ; add it again
.limit  lda #<COUNT_MAX         ; it stops at COUNT_MAX
        sta typed_count
        lda #>COUNT_MAX
        sta typed_count+1
.done   rts

; The characters a motion goes over within the cursor's line: from
; char_start up to (not with) char_end. A motion onto another line stops
; at the start or the end of this one. Returns with carry set if there
; are none.
!zone char_range
char_range
        lda motion_line         ; does the motion stay in the line?
        cmp cursor_line
        bne .other_line         ; no
        lda motion_line+1
        cmp cursor_line+1
        bne .other_line         ; no
        lda motion_col          ; yes
        cmp cursor_col
        bcs .rightward          ; it goes right
        sta char_start          ; it goes left: from it to the cursor
        lda cursor_col
        sta char_end
        jmp .inclusive          ; with its last character?
.rightward
        lda cursor_col          ; from the cursor to it
        sta char_start
        lda motion_col
        sta char_end
.inclusive
        lda motion_type
        and #MOTION_INCLUSIVE
        beq .within_line        ; not with the last character
        inc char_end            ; with it
        ; the end may not be past the end of the line
.within_line
        lda char_end
        cmp LINE_BUF+IMAGE_LEN
        bcc .check_empty        ; it is not
        lda LINE_BUF+IMAGE_LEN
        sta char_end
.check_empty
        lda char_start
        cmp char_end
        bcs .empty              ; nothing between them
        clc                     ; report: a range
        rts
.other_line
        lda cursor_line         ; the motion left the line: up or down?
        cmp motion_line
        lda cursor_line+1
        sbc motion_line+1
        bcs .upward             ; up
        lda cursor_col          ; down: from the cursor to the end of the line
        sta char_start
        lda LINE_BUF+IMAGE_LEN
        sta char_end
        jmp .within_line        ; (check it)
.upward lda #0                  ; up: from the start of the line to the cursor
        sta char_start
        lda cursor_col
        sta char_end
        jmp .within_line        ; (check it)
.empty  sec                     ; report: no range
        rts

; d, c or y on the characters from char_start to char_end in LINE_BUF.
!zone operate_on_chars
operate_on_chars
        jsr yank_chars          ; all three yank them
        lda operator_key
        cmp #KEY_Y
        bne .delete             ; d or c: delete them too
        lda char_start          ; y: the cursor goes to their start
        sta cursor_col
        sta want_col
        rts
.delete jsr begin_line_change   ; a change to this line (for undo)
        jsr delete_chars        ; delete them
        lda char_start          ; the cursor where they were
        sta cursor_col
        sta want_col
        lda #1
        sta line_buf_dirty
        sta redraw_cursor
        lda operator_key
        cmp #KEY_C
        beq .insert             ; c: insert text in their place
        jmp change_end          ; d: done (returning from there)
.insert lda #1                  ; the text typed is inserted once
        sta insert_times
        lda #0
        sta insert_repeat_prefix
        lda #MODE_INSERT
        jmp insert_mode         ; (returning from there)

; Delete the characters from char_start up to char_end from LINE_BUF.
!zone delete_chars
delete_chars
        ldx char_start
        ldy char_end
        ; move the rest of the line down over them, byte by byte
.move_char
        cpy LINE_BUF+IMAGE_LEN
        beq .moved              ; all moved
        lda LINE_BUF+IMAGE_TEXT,y
        sta LINE_BUF+IMAGE_TEXT,x
        inx
        iny
        bne .move_char          ; the next
.moved  stx LINE_BUF+IMAGE_LEN  ; the new length
        rts

; Begin a change to the cursor's line (one line, for undo).
!zone begin_line_change
begin_line_change
        lda cursor_line
        sta line_no
        lda cursor_line+1
        sta line_no+1
        lda #1
        sta line_count
        lda #0
        sta line_count+1
        jmp change_begin        ; (returning from there)

; d, c or y on the lines from range_first to range_last.
!zone operate_on_lines
operate_on_lines
        sec                     ; how many lines: last - first + 1
        lda range_last
        sbc range_first
        sta range_lines
        lda range_last+1
        sbc range_first+1
        sta range_lines+1
        inc range_lines
        bne .counted            ; no carry into the high byte
        inc range_lines+1
.counted
        jsr yank_lines          ; all three yank them
        lda #0                  ; did they fit into the register? (carry
        rol                     ; set: no, and a message says so)
        sta yank_failed
        lda operator_key
        cmp #KEY_Y
        beq .yank               ; y
        cmp #KEY_C
        beq .change             ; c
        jsr delete_lines        ; d: delete them
        lda range_first         ; the cursor onto the line after them
        sta motion_line
        lda range_first+1
        sta motion_line+1
        jsr motion_to_line      ; (onto its first non-blank)
        jsr apply_motion        ; move the cursor there
        lda #0
        sta redraw_from         ; redraw the whole screen
        lda yank_failed
        bne .done               ; keep the register's message
        ldx #<m_fewer_lines
        ldy #>m_fewer_lines
        jmp show_lines_message  ; "3 fewer lines" (returning from there)
.yank   lda range_first         ; y: the cursor to the first line
        sta cursor_line
        lda range_first+1
        sta cursor_line+1
        lda yank_failed
        bne .done               ; keep the register's message
        ldx #<m_lines_yanked
        ldy #>m_lines_yanked
        jmp show_lines_message  ; "3 lines yanked" (returning from there)
.change lda range_first         ; c: a change to all of the lines
        sta line_no
        lda range_first+1
        sta line_no+1
        lda range_lines
        sta line_count
        lda range_lines+1
        sta line_count+1
        jsr change_begin        ; (for undo)
        lda range_last          ; the new line takes the flags of the
        sta line_no             ; last line (has it a RETURN after it?)
        lda range_last+1
        sta line_no+1
        jsr line_ptr            ; find it
        ldy #IMAGE_FLAGS
        lda (rec_ptr),y
        sta new_line_flags
        lda #0
        sta line_buf_valid
        lda range_lines         ; more than one line?
        cmp #2
        lda range_lines+1
        sbc #0
        bcc .one_line           ; one
        clc                     ; more: all but the first go
        lda range_first
        adc #1
        sta line_no
        lda range_first+1
        adc #0
        sta line_no+1
        sec
        lda range_lines
        sbc #1
        sta line_count
        lda range_lines+1
        sbc #0
        sta line_count+1
        jsr free_range_records  ; their records are freed
        jsr index_delete        ; and they leave the index
        ; NOTE: a known bug: with more than one line, c stops here. The
        ; first line keeps its text and insert mode is not entered.
.done   rts
.one_line
        lda range_first         ; the first line becomes empty,
        sta cursor_line         ; with the cursor on it
        sta line_no
        lda range_first+1
        sta cursor_line+1
        sta line_no+1
        jsr line_buf_load       ; load it
        lda new_line_flags
        sta LINE_BUF+IMAGE_FLAGS
        lda #0
        sta LINE_BUF+IMAGE_LEN
        sta cursor_col
        sta redraw_from         ; redraw the whole screen
        lda #1
        sta line_buf_dirty
        sta insert_times        ; the text typed is inserted once
        lda #0
        sta insert_repeat_prefix
        lda #MODE_INSERT
        jmp insert_mode         ; insert text in it (returning from there)

; Show "<range_lines><the message at X/Y>" ("3 fewer lines"), but only
; for 3 lines or more, as vi does.
!zone show_lines_message
show_lines_message
.show_from = 3                  ; fewer lines than this get no message
        lda range_lines+1
        bne .show               ; hundreds: show it
        lda range_lines
        cmp #.show_from
        bcs .show               ; enough: show it
        rts                     ; too few: no message
.show   stx lines_message       ; (the message's address)
        sty lines_message+1
        lda #0
        sta message_len         ; a new message
        lda range_lines
        sta number
        lda range_lines+1
        sta number+1
        jsr message_add_number  ; the number of lines
        ldx lines_message
        ldy lines_message+1
        jmp message_add         ; and the message (returning from there)

; Delete the lines from range_first on, range_lines of them, as one
; change. Deleting every line leaves one empty line.
!zone delete_lines
delete_lines
        lda range_first
        sta line_no
        lda range_first+1
        sta line_no+1
        lda range_lines
        sta line_count
        lda range_lines+1
        sta line_count+1
        jsr change_begin        ; a change to them (for undo)
        lda #0
        sta line_buf_valid
        jsr free_range_records  ; their records are freed
        lda line_count          ; all of the lines?
        cmp total_lines
        bne .some               ; no
        lda line_count+1
        cmp total_lines+1
        bne .some               ; no
        jsr index_delete        ; yes: they leave the index,
        lda #0                  ; and one empty line takes their place
        sta line_no
        sta line_no+1
        sta line_count+1
        lda #1
        sta line_count
        jsr index_insert        ; (the empty line)
        ldx #<m_no_lines
        ldy #>m_no_lines
        jsr message_set         ; "--no lines in buffer--"
        jmp change_end          ; done (returning from there)
.some   jsr index_delete        ; they leave the index
        jmp change_end          ; done (returning from there)

; Give back the records of the lines from line_no on, line_count of
; them, but not the ones undo still needs. line_no and line_count are
; kept.
!zone free_range_records
free_range_records
        lda line_no
        sta free_line
        lda line_no+1
        sta free_line+1
        lda line_count
        sta free_lines_left
        lda line_count+1
        sta free_lines_left+1
        ; one line after another
.next_line
        lda free_lines_left
        ora free_lines_left+1
        beq .done               ; all of them
        lda free_line
        sta line_no
        lda free_line+1
        sta line_no+1
        jsr get_line_rec        ; the line's first record
        lda undo_valid
        beq .free               ; nothing to undo: free its records
        jsr rec_protected       ; does undo need them?
        bcs .keep               ; yes: keep them
.free   jsr free_line_records   ; give them back
.keep   inc free_line           ; on to the next line
        bne .count              ; no carry into the high byte
        inc free_line+1
.count  lda free_lines_left     ; one fewer to do
        bne .count_low          ; no borrow from the high byte
        dec free_lines_left+1
.count_low
        dec free_lines_left
        jmp .next_line          ; see to the next
.done   sec                     ; line_no back to the first line
        lda free_line
        sbc line_count
        sta line_no
        lda free_line+1
        sbc line_count+1
        sta line_no+1
        rts

; cw and cW: change to the end of the word (count words), as vi does
; (not to the start of the next one, as w would). On a blank or an empty
; line, they change count characters, as cl.
!zone change_word
change_word
        lda #0                  ; cW: words separated by blanks only
        ldx motion_key
        cpx #KEY_SHIFT_W
        bne .big_word_set       ; cw
        lda #1
.big_word_set
        sta big_word
        lda LINE_BUF+IMAGE_LEN
        beq .like_cl            ; an empty line: as cl
        ldx cursor_col
        lda LINE_BUF+IMAGE_TEXT,x
        jsr char_class          ; what is the cursor on?
        cmp #CLASS_BLANK
        beq .like_cl            ; a blank: as cl
        sta word_class
        ; find the end of the cursor's word: on while the class stays
.word_char
        inx
        cpx LINE_BUF+IMAGE_LEN
        bcs .word_end           ; the end of the line
        lda LINE_BUF+IMAGE_TEXT,x
        jsr char_class          ; (its class)
        cmp word_class
        beq .word_char          ; still in the word
.word_end
        dex                     ; its last character
        stx pos_col
        lda cursor_line
        sta pos_line
        lda cursor_line+1
        sta pos_line+1
        jsr pos_load_line       ; the position for word_end_once
        lda times_byte
        sta words_left
        ; on to the ends of the next words, while the count lasts
.next_word
        dec words_left
        beq .in_line            ; enough words
        jsr word_end_once       ; the next word's end
        bcs .in_line            ; the end of the text
        lda pos_line            ; still in the cursor's line?
        cmp cursor_line
        bne .to_line_end        ; no: up to the end of the line
        lda pos_line+1
        cmp cursor_line+1
        bne .to_line_end        ; no: up to the end of the line
        jmp .next_word          ; yes: on to the next word
.to_line_end
        lda LINE_BUF+IMAGE_LEN
        sta char_end
        jmp .change             ; change up to there
.in_line
        ldx pos_col             ; up to and with the word's last character
        inx
        stx char_end
.change lda cursor_col          ; from the cursor
        sta char_start
        lda #KEY_C
        sta operator_key
        jmp operate_on_chars    ; change them (returning from there)
.like_cl
        lda cursor_col          ; count characters from the cursor
        sta char_start
        clc
        adc times_byte
        bcs .to_end             ; past column 255: up to the end of the line
        cmp LINE_BUF+IMAGE_LEN
        bcc .end_set            ; within the line
.to_end lda LINE_BUF+IMAGE_LEN  ; up to the end of the line
.end_set
        sta char_end
        lda #KEY_C
        sta operator_key
        jmp operate_on_chars    ; change them (returning from there)

;======================================================================
; Simple editing commands
;======================================================================
!zone delete_change_commands
; x: delete count characters from the cursor's on.
command_delete_char
        lda LINE_BUF+IMAGE_LEN
        beq .done               ; an empty line: nothing to delete
        lda cursor_col          ; from the cursor,
        sta char_start
        clc                     ; count characters
        adc times_byte
        bcs .to_end             ; past column 255: to the end of the line
        cmp LINE_BUF+IMAGE_LEN
        bcc .end_set            ; within the line
.to_end lda LINE_BUF+IMAGE_LEN  ; to the end of the line
.end_set
        sta char_end
        lda #KEY_D              ; delete them, as d would
        sta operator_key
        jmp operate_on_chars    ; (returning from there)
.done   rts                     ; (X and D end here too when there is nothing to do)

; X: delete count characters before the cursor.
command_delete_char_back
        lda cursor_col
        beq .done               ; in column 0: nothing before it
        sta char_end            ; up to the cursor,
        sec                     ; from count characters before it
        sbc times_byte
        bcs .start_set          ; still in the line
        lda #0                  ; past its start: from column 0
.start_set
        sta char_start
        lda #KEY_D              ; delete them, as d would
        sta operator_key
        jmp operate_on_chars    ; (returning from there)

; D: delete to the end of the line.
command_delete_to_end
        lda cursor_col          ; from the cursor
        sta char_start
        lda LINE_BUF+IMAGE_LEN  ; to the end of the line
        sta char_end
        cmp char_start
        beq .done               ; nothing there
        bcc .done               ; nothing there
        lda #KEY_D              ; delete them, as d would
        sta operator_key
        jmp operate_on_chars    ; (returning from there)

; C: change to the end of the line.
command_change_to_end
        lda cursor_col          ; from the cursor
        sta char_start
        lda LINE_BUF+IMAGE_LEN  ; to the end of the line
        sta char_end
        lda #KEY_C              ; change them, as c would
        sta operator_key
        jmp operate_on_chars    ; (returning from there)

; s: change count characters from the cursor's on (on an empty line,
; just insert).
command_substitute_chars
        lda #KEY_C              ; change them, as c would
        sta operator_key
        lda LINE_BUF+IMAGE_LEN
        bne .from_cursor        ; the line has characters
        lda #0                  ; an empty line: none, just insert
        sta char_start
        sta char_end
        jmp operate_on_chars    ; (returning from there)
.from_cursor
        lda cursor_col          ; from the cursor,
        sta char_start
        clc                     ; count characters
        adc times_byte
        bcs .to_end_s           ; past column 255: to the end of the line
        cmp LINE_BUF+IMAGE_LEN
        bcc .end_set_s          ; within the line
.to_end_s
        lda LINE_BUF+IMAGE_LEN  ; to the end of the line
.end_set_s
        sta char_end
        jmp operate_on_chars    ; (returning from there)

; S: change count whole lines, as cc does.
command_substitute_lines
        lda #KEY_C
        sta operator_key
        jsr count_lines_range   ; count lines from the cursor's
        jmp operate_on_lines    ; change them (returning from there)

; Y: yank count whole lines, as yy does.
command_yank_lines
        lda #KEY_Y
        sta operator_key
        jsr count_lines_range   ; count lines from the cursor's
        jmp operate_on_lines    ; yank them (returning from there)

; r: replace count characters with the next key typed (r RETURN splits
; the line there).
!zone command_replace_char
command_replace_char
        jsr get_key             ; the character to put
        cmp #KEY_ESC
        beq .done               ; ESC: no command
        cmp #KEY_RETURN
        beq .split              ; RETURN: split the line
        cmp #KEY_CTRL_V
        bne .have_char          ; an ordinary character
        jsr get_literal         ; CTRL-V: any character, typed as its code
.have_char
        sta replace_with
        clc                     ; are there count characters from the cursor?
        lda cursor_col
        adc times_byte
        bcs .done               ; no: no command
        cmp LINE_BUF+IMAGE_LEN
        beq .enough             ; just enough
        bcs .done               ; no: no command
.enough sta char_end
        jsr begin_line_change   ; a change to this line (for undo)
        ldx cursor_col
        ; replace them one by one
.replace
        lda replace_with
        sta LINE_BUF+IMAGE_TEXT,x
        inx
        cpx char_end
        bne .replace            ; the next
        dex                     ; the cursor on the last one replaced
        stx cursor_col
        stx want_col
        lda #1
        sta line_buf_dirty
        sta redraw_cursor
        jmp change_end          ; done (returning from there)
.split  lda LINE_BUF+IMAGE_LEN
        beq .done               ; an empty line: nothing to replace
        jsr begin_line_change   ; a change to this line (for undo)
        lda cursor_col          ; the character at the cursor goes
        sta char_start
        clc
        adc #1
        sta char_end
        jsr delete_chars        ; (deleted)
        lda #1
        sta line_buf_dirty
        jsr split_line          ; and the line splits there
        jsr change_end          ; done
        lda #0                  ; the cursor at the start of the new line
        sta cursor_col
        sta want_col
.done   rts

; ~ (the pound key, as the C64 has no ~): switch count characters
; between small and capital letters, moving past them.
!zone command_toggle_case
command_toggle_case
.left = scratch4                ; characters still to switch
        lda LINE_BUF+IMAGE_LEN
        beq .done               ; an empty line
        jsr begin_line_change   ; a change to this line (for undo)
        lda times_byte
        sta .left
        ldx cursor_col
        ; switch one character after another
.next_char
        lda LINE_BUF+IMAGE_TEXT,x
        jsr toggle_case         ; switched
        sta LINE_BUF+IMAGE_TEXT,x
        inx
        cpx LINE_BUF+IMAGE_LEN
        bcs .at_end             ; the end of the line
        dec .left
        bne .next_char          ; more to switch
.at_end cpx LINE_BUF+IMAGE_LEN  ; the cursor after them, but on the line
        bcc .cursor_set         ; it is
        ldx LINE_BUF+IMAGE_LEN  ; past its end: on its last character
        dex
.cursor_set
        stx cursor_col
        stx want_col
        lda #1
        sta line_buf_dirty
        sta redraw_cursor
        jmp change_end          ; done (returning from there)
.done   rts

; A small letter in A becomes a capital, a capital becomes small; other
; characters stay as they are.
toggle_case
        cmp #PET_LETTER_A
        bcc .not_letter         ; below the letters
        cmp #PET_LETTER_Z+1
        bcc .to_capital         ; a small letter
        cmp #PET_CAPITAL_A_2
        bcc .not_letter         ; between the two sets
        cmp #PET_CAPITAL_Z_2+1
        bcc .to_small_2         ; a capital, from the second set
        cmp #PET_CAPITAL_A
        bcc .not_letter         ; graphics characters
        cmp #PET_CAPITAL_Z+1
        bcs .not_letter         ; above the capitals
        and #255-PET_CAPITAL_BIT ; a capital: to small
        rts
.to_capital
        ora #PET_CAPITAL_BIT
        rts
.to_small_2
        sec
        sbc #PET_CAPITAL_A_2-PET_LETTER_A
.not_letter
        rts

; J: join count lines (at least 2) into one.
!zone command_join
command_join
.lines_left = scratch3          ; the lines from the cursor's to the end
        lda times_byte          ; count lines, at least 2
        cmp #2
        bcs .count_set          ; 2 or more
        lda #2
.count_set
        sta join_left
        sec                     ; but no more than there are
        lda total_lines
        sbc cursor_line
        sta .lines_left
        lda total_lines+1
        sbc cursor_line+1
        bne .enough_lines       ; hundreds: enough
        lda .lines_left
        cmp join_left
        bcs .enough_lines       ; enough
        sta join_left           ; fewer: as many as there are
.enough_lines
        lda join_left
        cmp #2
        bcc .done               ; on the last line: nothing to join
        lda cursor_line         ; a change to all of them (for undo)
        sta line_no
        lda cursor_line+1
        sta line_no+1
        lda join_left
        sta line_count
        lda #0
        sta line_count+1
        jsr change_begin        ; (begun)
        dec join_left           ; joins: one fewer than the lines
        ; join the next line onto this one, again and again
.join_one
        jsr join_next_line      ; join one
        bcs .stop               ; it would be too long: stop
        dec join_left
        bne .join_one           ; more to join
.stop   jsr change_end          ; done
        lda cursor_col
        sta want_col
        lda #0
        sta redraw_from         ; redraw the whole screen
.done   rts

; Join the line after the cursor's onto LINE_BUF as vi does: its leading
; blanks go, and one space comes between the two (none if this line is
; empty or ends in a space, or the next has only blanks). Returns with
; carry set, and a message, if the line would be too long.
!zone join_next_line
join_next_line
.next_len   = scratch3          ; the next line's length
.text_start = scratch4          ; its first character that is not a blank
.add_space  = scratch5          ; 1: a space goes between them
        clc
        lda cursor_line
        adc #1
        sta line_no
        lda cursor_line+1
        adc #0
        sta line_no+1
        jsr line_ptr_tmp        ; find the next line
        clc                     ; entry_ptr: its text
        lda rec_ptr
        adc #IMAGE_TEXT
        sta entry_ptr
        lda rec_ptr+1
        adc #0
        sta entry_ptr+1
        ldy #IMAGE_LEN
        lda (rec_ptr),y
        sta .next_len
        ldy #0
        ; skip its leading blanks
.skip_blank
        cpy .next_len
        beq .skipped            ; the end of the line
        lda (entry_ptr),y
        cmp #PET_SPACE
        beq .blank              ; a space
        cmp #PET_SHIFTED_SPACE
        bne .skipped            ; not a blank: the text starts here
.blank  iny
        bne .skip_blank         ; the next
.skipped
        sty .text_start
        lda #0                  ; a space between them?
        sta .add_space
        ldx LINE_BUF+IMAGE_LEN
        beq .space_set          ; this line is empty: no
        lda LINE_BUF+IMAGE_TEXT-1,x ; (its last character)
        cmp #PET_SPACE
        beq .space_set          ; it ends in a space: no
        lda .text_start
        cmp .next_len
        beq .space_set          ; the next line has only blanks: no
        inc .add_space          ; yes
.space_set
        sec                     ; will it fit? the next line's text,
        lda .next_len
        sbc .text_start
        clc
        adc .add_space          ; the space,
        bcs .too_long           ; (too long)
        adc LINE_BUF+IMAGE_LEN  ; and this line
        bcs .too_long           ; (too long)
        cmp #LINE_MAX+1
        bcs .too_long           ; too long
        lda LINE_BUF+IMAGE_LEN  ; the cursor at the join
        sta cursor_col
        ldx LINE_BUF+IMAGE_LEN
        lda .add_space
        beq .append             ; no space
        lda #PET_SPACE          ; the space
        sta LINE_BUF+IMAGE_TEXT,x
        inx
.append ldy .text_start
        ; append the next line's text, byte by byte
.append_char
        cpy .next_len
        beq .appended           ; all of it
        lda (entry_ptr),y
        sta LINE_BUF+IMAGE_TEXT,x
        inx
        iny
        bne .append_char        ; the next
.appended
        stx LINE_BUF+IMAGE_LEN
        ldy #IMAGE_FLAGS        ; the joined line takes the next line's flags
        lda (rec_ptr),y
        sta LINE_BUF+IMAGE_FLAGS
        lda #1
        sta line_buf_dirty
        clc                     ; the next line goes:
        lda cursor_line
        adc #1
        sta line_no
        lda cursor_line+1
        adc #0
        sta line_no+1
        lda #1
        sta line_count
        lda #0
        sta line_count+1
        jsr free_range_records  ; its record is freed
        jsr index_delete        ; and it leaves the index
        clc                     ; report: joined
        rts
.too_long
        ldx #<m_line_too_long
        ldy #>m_line_too_long
        jsr message_set         ; "line too long"
        sec                     ; report: not joined
        rts

;----------------------------------------------------------------------
; p: put the register's text after the cursor (lines: below its line);
; P: before it (lines: above).
!zone command_put
command_put_after
        lda #0
        beq .put                ; (always taken)
command_put_before
        lda #1
.put    sta put_before
        lda yank_type
        bne .not_empty          ; the register holds something
        ldx #<m_register_empty
        ldy #>m_register_empty
        jmp message_set         ; "nothing in register" (returning from there)
.not_empty
        cmp #YANK_CHARS
        bne put_lines           ; whole lines
        jmp put_chars           ; characters (returning from there)

; Put count copies of the yanked lines below (or, with P, above) the
; cursor's line.
put_lines
.copies     = scratch5          ; copies still to count (2 bytes)
.lines_left = scratch5          ; lines of this copy still to put (2 bytes)
.new_nlines = byte_count        ; (shared counter) the lines there will be
.record_ptr = screen_ptr        ; (shared pointer) a line in the register
        lda #0                  ; the lines put: the register's lines times
        sta put_total           ; the count
        sta put_total+1
        lda times
        sta .copies
        lda times+1
        sta .copies+1
        ; add the register's lines once for each copy
.add_copy
        lda .copies
        ora .copies+1
        beq .total_known        ; all copies added
        clc
        lda put_total
        adc yank_count
        sta put_total
        lda put_total+1
        adc yank_count+1
        sta put_total+1
        bcs .too_many           ; over 65535
        lda #<MAX_LINES
        cmp put_total
        lda #>MAX_LINES
        sbc put_total+1
        bcc .too_many           ; over MAX_LINES
        lda .copies             ; one copy fewer to add
        bne .copies_low         ; no borrow from the high byte
        dec .copies+1
.copies_low
        dec .copies
        jmp .add_copy           ; add the next
.total_known
        clc                     ; and the text with them: no more than MAX_LINES
        lda total_lines
        adc put_total
        sta .new_nlines
        lda total_lines+1
        adc put_total+1
        sta .new_nlines+1
        bcs .too_many           ; over 65535
        lda #<MAX_LINES
        cmp .new_nlines
        lda #>MAX_LINES
        sbc .new_nlines+1
        bcs .room               ; there is room
.too_many
        ldx #<m_too_many_lines
        ldy #>m_too_many_lines
        jmp message_set         ; "too many lines" (returning from there)
.room   lda #0                  ; the last line put gets these flags
        sta new_line_flags
        lda cursor_line         ; where they go: P at the cursor's line,
        sta put_at_line
        lda cursor_line+1
        sta put_at_line+1
        lda put_before
        bne .change             ; P
        inc put_at_line         ; p: the line after it
        bne .after              ; no carry into the high byte
        inc put_at_line+1
.after  lda LINE_BUF+IMAGE_FLAGS ; is the cursor's line the last, with no RETURN
        and #LINE_NO_RETURN     ; after it?
        beq .change             ; no
        sta new_line_flags      ; yes: the last line put takes that over,
        jsr begin_line_change   ; and the cursor's line gets a RETURN
        lda LINE_BUF+IMAGE_FLAGS
        and #255-LINE_NO_RETURN
        sta LINE_BUF+IMAGE_FLAGS
        lda #1
        sta line_buf_dirty
        jsr line_buf_commit     ; (written back)
        jmp .make_room          ; on to the new lines
.change lda put_at_line         ; a change that adds lines at put_at_line
        sta line_no             ; (for undo)
        lda put_at_line+1
        sta line_no+1
        lda #0
        sta line_count
        sta line_count+1
        jsr change_begin        ; (begun)
.make_room
        lda #0                  ; the lines below move: LINE_BUF's line
        sta line_buf_valid      ; number is no longer right
        lda put_at_line         ; room in the index for put_total lines
        sta line_no
        lda put_at_line+1
        sta line_no+1
        lda put_total
        sta line_count
        lda put_total+1
        sta line_count+1
        jsr index_insert        ; (made)
        lda put_at_line         ; the first goes there
        sta put_line
        lda put_at_line+1
        sta put_line+1
        lda times               ; count copies
        sta put_copies_left
        lda times+1
        sta put_copies_left+1
        ; one copy of the register after another
.next_copy
        lda #<YANK_BUF          ; from the register's first line
        sta yank_ptr
        lda #>YANK_BUF
        sta yank_ptr+1
        lda yank_count
        sta .lines_left
        lda yank_count+1
        sta .lines_left+1
        ; one line of the register after another: copy it into
        ; WORK_LINE_BUF, then into a new record
.next_line
        lda yank_ptr
        sta .record_ptr
        lda yank_ptr+1
        sta .record_ptr+1
        jsr hidden_ram_on       ; (the register is in the RAM under the KERNAL)
        ldy #IMAGE_LEN          ; the size of its record: flags, length, text
        lda (.record_ptr),y
        clc
        adc #IMAGE_TEXT
        sta write_len
        tax
        ldy #0
        ; copy it byte by byte
.copy_byte
        lda (.record_ptr),y
        sta WORK_LINE_BUF,y
        iny
        dex
        bne .copy_byte          ; the next
        jsr hidden_ram_off      ; (the KERNAL and I/O back)
        clc                     ; on to the register's next line
        lda yank_ptr
        adc write_len
        sta yank_ptr
        bcc .flags              ; no carry into the high byte
        inc yank_ptr+1
.flags  lda .lines_left         ; the last line of this copy?
        cmp #1
        bne .write              ; no
        lda .lines_left+1
        bne .write              ; no
        lda WORK_LINE_BUF+IMAGE_FLAGS ; yes: it has a RETURN after it,
        and #255-LINE_NO_RETURN
        sta WORK_LINE_BUF+IMAGE_FLAGS
        lda put_copies_left     ; and if it is the last copy's:
        cmp #1
        bne .write              ; (it is not)
        lda put_copies_left+1
        bne .write              ; (it is not)
        lda WORK_LINE_BUF+IMAGE_FLAGS ; the flags kept for the last line
        ora new_line_flags
        sta WORK_LINE_BUF+IMAGE_FLAGS
.write  lda .lines_left         ; (keeping .lines_left)
        pha
        lda .lines_left+1
        pha
        lda #<WORK_LINE_BUF     ; write the line
        sta image_ptr
        lda #>WORK_LINE_BUF
        sta image_ptr+1
        lda #0
        jsr store_line          ; as a chain of new records (now, or later)
        bcs .cache_full         ; the REL file is full (the message is set)
        lda put_line
        sta line_no
        lda put_line+1
        sta line_no+1
        jsr set_line_rec        ; the line starts in the chain's first record
        lda #<WORK_LINE_BUF
        sta io_ptr
        lda #>WORK_LINE_BUF
        sta io_ptr+1
        jsr cache_line          ; the line cache has it too (waiting, without an REU)
        pla
        sta .lines_left+1
        pla
        sta .lines_left
        inc put_line            ; on to the next line
        bne .count_line         ; no carry into the high byte
        inc put_line+1
.count_line
        lda .lines_left         ; one line fewer in this copy
        bne .lines_low          ; no borrow from the high byte
        dec .lines_left+1
.lines_low
        dec .lines_left
        lda .lines_left
        ora .lines_left+1
        beq .copy_done          ; this copy is done
        jmp .next_line          ; put its next line
.copy_done
        lda put_copies_left     ; one copy fewer
        bne .copies_left_low    ; no borrow from the high byte
        dec put_copies_left+1
.copies_left_low
        dec put_copies_left
        lda put_copies_left
        ora put_copies_left+1
        beq .done               ; all copies put
        jmp .next_copy          ; put the next copy
.cache_full
        pla                     ; (drop the kept .lines_left)
        pla
.done   jsr change_end          ; done
        lda put_at_line         ; the cursor onto the first line put
        sta motion_line
        lda put_at_line+1
        sta motion_line+1
        jsr motion_to_line      ; (onto its first non-blank)
        jsr apply_motion        ; move it there
        lda #0
        sta redraw_from         ; redraw the whole screen
        lda put_total
        sta range_lines
        lda put_total+1
        sta range_lines+1
        ldx #<m_more_lines
        ldy #>m_more_lines
        jmp show_lines_message  ; "3 more lines" (returning from there)

; Put count copies of the yanked characters after (or, with P, at) the
; cursor.
!zone put_chars
put_chars
.total       = scratch5         ; the characters put (2 bytes)
.copies_left = scratch7         ; copies still to put
.byte        = scratch3         ; a byte being moved
        lda #0                  ; the characters put: the register's times the
        sta .total              ; count (at most 255)
        sta .total+1
        ldx times_byte
        ; add the register's length once for each copy
.add_copy
        clc
        lda .total
        adc yank_count
        sta .total
        bcc .added              ; no carry into the high byte
        inc .total+1
.added  dex
        bne .add_copy           ; the next copy
        lda .total+1
        bne .too_long           ; 256 or more: too long
        clc                     ; and the line with them: no longer than LINE_MAX
        lda .total
        adc LINE_BUF+IMAGE_LEN
        bcs .too_long           ; (too long)
        cmp #LINE_MAX+1
        bcs .too_long           ; too long
        lda cursor_col          ; where they go: P at the cursor,
        ldx put_before
        bne .column_set         ; (P)
        ldx LINE_BUF+IMAGE_LEN
        beq .column_set         ; p on an empty line: at column 0
        clc                     ; p: after the cursor
        adc #1
.column_set
        sta put_column
        jsr begin_line_change   ; a change to this line (for undo)
        lda times_byte
        sta .copies_left
        ; put one copy after another
.next_copy
        ldx LINE_BUF+IMAGE_LEN
        ; make room: move the characters from put_column on up by the
        ; register's length, the last first
.move_up
        cpx put_column
        beq .room_made          ; all moved
        dex
        lda LINE_BUF+IMAGE_TEXT,x
        sta .byte
        txa
        clc
        adc yank_count
        tay
        lda .byte
        sta LINE_BUF+IMAGE_TEXT,y
        jmp .move_up            ; the one before
.room_made
        ldy #0
        ldx put_column
        jsr hidden_ram_on       ; (the register is in the RAM under the KERNAL)
        ; copy the register's characters into the room
.copy_char
        cpy yank_count
        beq .copied             ; all of them
        lda YANK_BUF,y
        sta LINE_BUF+IMAGE_TEXT,x
        inx
        iny
        bne .copy_char          ; the next
.copied jsr hidden_ram_off      ; (the KERNAL and I/O back)
        stx put_column          ; the next copy goes after this one
        clc
        lda LINE_BUF+IMAGE_LEN
        adc yank_count
        sta LINE_BUF+IMAGE_LEN
        dec .copies_left
        bne .next_copy          ; more copies
        ldx put_column          ; the cursor on the last character put
        beq .cursor_set         ; (none put before column 0)
        dex
.cursor_set
        stx cursor_col
        stx want_col
        lda #1
        sta line_buf_dirty
        sta redraw_cursor
        jmp change_end          ; done (returning from there)
.too_long
        ldx #<m_line_too_long
        ldy #>m_line_too_long
        jmp message_set         ; "line too long" (returning from there)

;----------------------------------------------------------------------
; u: undo the last change (vi style: only the last one; u again redoes
; it). CTRL-R: redo it.
!zone command_undo
command_undo
        lda undo_valid
        beq .oldest             ; nothing to undo
        lda undo_undone
        bne .oldest             ; undone already
        jsr undo_swap           ; undo it
        bcs .too_many           ; no room for the lines
        lda #1
        sta undo_undone
        lda undo_curline        ; the cursor where it was before the change
        sta cursor_line
        lda undo_curline+1
        sta cursor_line+1
        lda undo_curcol
        sta cursor_col
        sta want_col
        jmp .redraw             ; and redraw
.oldest ldx #<m_oldest_change
        ldy #>m_oldest_change
        jmp message_set         ; "already at oldest change" (returning from there)
command_redo
        lda undo_valid
        beq .newest             ; nothing to redo
        lda undo_undone
        beq .newest             ; not undone
        jsr undo_swap           ; redo it
        bcs .too_many           ; no room for the lines
        lda #0
        sta undo_undone
        lda undo_line           ; the cursor at the start of the change
        sta cursor_line
        lda undo_line+1
        sta cursor_line+1
        lda #0
        sta cursor_col
        sta want_col
.redraw lda #0                  ; redraw the whole screen
        sta redraw_from
        rts
.newest ldx #<m_newest_change
        ldy #>m_newest_change
        jmp message_set         ; "already at newest change" (returning from there)
.too_many
        ldx #<m_too_many_lines
        ldy #>m_too_many_lines
        jmp message_set         ; "too many lines" (returning from there)

; .: repeat the last change, by typing its keys again (a new count
; replaces the one it had).
!zone command_repeat
command_repeat
        lda dot_repeat_len
        beq .done               ; no change to repeat
        lda has_count
        bne .new_count          ; a count was typed: it is used
        lda dot_repeat_has_count
        beq .queue_keys         ; the change had no count either
        lda dot_repeat_count    ; the change's own count
        sta number
        lda dot_repeat_count+1
        sta number+1
        jmp .queue_count        ; is typed again
.new_count
        lda typed_count
        sta number
        lda typed_count+1
        sta number+1
.queue_count
        jsr number_to_text      ; the count's digits
        ldy #0
        ; queue the digits, one by one
.queue_digit
        cpy number_len
        beq .queue_keys         ; all of them
        lda number_text,y
        jsr key_queue_add       ; queue the digit
        iny
        bne .queue_digit        ; the next
.queue_keys
        ldy #0
        ; queue the change's keys, one by one
.queue_key
        cpy dot_repeat_len
        beq .done               ; all of them
        lda dot_repeat_keys,y
        jsr key_queue_add       ; queue the key
        iny
        bne .queue_key          ; the next
.done   rts

;======================================================================
; Insert mode
;======================================================================
!zone insert_commands
; i: insert text before the cursor (count times).
command_insert
        jsr begin_line_change   ; a change to this line (for undo)
        lda times_byte          ; the text typed goes in count times
        sta insert_times
        lda #0
        sta insert_repeat_prefix
        lda #MODE_INSERT
        jmp insert_mode         ; (returning from there)
; a: insert text after the cursor.
command_append
        lda LINE_BUF+IMAGE_LEN
        beq command_insert      ; an empty line: at column 0
        inc cursor_col          ; after the cursor
        jmp command_insert      ; insert there
; I: insert text before the line's first character that is not a blank.
command_insert_at_text
        lda #<LINE_BUF
        sta rec_ptr
        lda #>LINE_BUF
        sta rec_ptr+1
        jsr first_non_blank     ; which column is it?
        sta cursor_col
        jmp command_insert      ; insert there
; A: insert text at the end of the line.
command_append_at_end
        lda LINE_BUF+IMAGE_LEN
        sta cursor_col
        jmp command_insert      ; insert there
; R: type over the text (replace mode).
command_replace_mode
        jsr begin_line_change   ; a change to this line (for undo)
        lda #1                  ; the text typed goes in once
        sta insert_times
        lda #0
        sta insert_repeat_prefix
        lda #MODE_REPLACE
        jmp insert_mode         ; (returning from there)

; o: open a new line below the cursor's and insert text in it; O: above.
!zone command_open
command_open_below
        jsr check_room_for_line ; can the text take another line?
        bcs .done               ; no
        lda LINE_BUF+IMAGE_FLAGS
        and #LINE_NO_RETURN
        beq .plain              ; the line has a RETURN after it
        jsr begin_line_change   ; it is the last line, with no RETURN: it gets
        lda LINE_BUF+IMAGE_FLAGS ; one, and the new line takes over the flag
        and #255-LINE_NO_RETURN
        sta LINE_BUF+IMAGE_FLAGS
        lda #1
        sta line_buf_dirty
        jsr line_buf_commit     ; (written back)
        lda #LINE_NO_RETURN
        sta new_line_flags
        jmp .open               ; open the line
.plain  clc                     ; a change that adds a line after the cursor's
        lda cursor_line         ; (for undo)
        adc #1
        sta line_no
        lda cursor_line+1
        adc #0
        sta line_no+1
        lda #0
        sta line_count
        sta line_count+1
        sta new_line_flags
        jsr change_begin        ; (begun)
.open   clc                     ; the new line is the one after the cursor's
        lda cursor_line
        adc #1
        sta cursor_line
        lda cursor_line+1
        adc #0
        sta cursor_line+1
        jmp open_line_here      ; open it (returning from there)
.done   rts                     ; (O ends here too when there is no room)

command_open_above
        jsr check_room_for_line ; can the text take another line?
        bcs .done               ; no
        lda cursor_line         ; a change that adds a line at the cursor's
        sta line_no             ; (for undo)
        lda cursor_line+1
        sta line_no+1
        lda #0
        sta line_count
        sta line_count+1
        sta new_line_flags
        jsr change_begin        ; (begun)
; Insert an empty line at cursor_line (with new_line_flags) and go into
; insert mode on it.
open_line_here
        lda #0
        sta line_buf_valid
        lda cursor_line
        sta line_no
        sta line_buf_line
        lda cursor_line+1
        sta line_no+1
        sta line_buf_line+1
        lda #1
        sta line_count
        lda #0
        sta line_count+1
        jsr index_insert        ; the new line
        lda new_line_flags      ; empty, in LINE_BUF
        sta LINE_BUF+IMAGE_FLAGS
        lda #0
        sta LINE_BUF+IMAGE_LEN
        sta cursor_col
        sta redraw_from         ; redraw the whole screen
        lda #1
        sta line_buf_valid
        sta line_buf_dirty
        lda times_byte          ; the text typed goes in count times,
        sta insert_times
        lda #KEY_RETURN         ; each time on a new line of its own
        sta insert_repeat_prefix
        lda #MODE_INSERT
        jmp insert_mode         ; (returning from there)

; Can the text take another line? Returns with carry set, and a message,
; if it cannot.
check_room_for_line
        lda total_lines
        cmp #<MAX_LINES
        lda total_lines+1
        sbc #>MAX_LINES
        bcc .room               ; fewer than MAX_LINES: yes
        ldx #<m_too_many_lines
        ldy #>m_too_many_lines
        jsr message_set         ; "too many lines"
        sec
.room   rts

; Insert mode (and replace mode, A = the mode): take keys and put them
; into the text until ESC. The change has begun already. The keys typed
; are kept, so that a count can type them again.
!zone insert_mode
insert_mode
        sta mode
        lda #0                  ; no keys kept yet
        sta insert_len
        lda #1
        sta insert_repeatable
        ; show the text, take a key and act on it, until ESC
.next_key
        jsr fix_cursor          ; keep the cursor in the text and on the screen
        jsr refresh             ; redraw what changed
        jsr cursor_to_text      ; the cursor on its character
        jsr get_key             ; wait for a key
        cmp #KEY_ESC
        bne .not_escape         ; not ESC
        jmp .escape             ; ESC: leave insert mode
.not_escape
        cmp #KEY_RETURN
        beq .return             ; RETURN: split the line
        cmp #KEY_DEL
        beq .backspace          ; DEL: delete before the cursor
        cmp #KEY_CTRL_V
        beq .literal            ; CTRL-V: a character by its code
        cmp #KEY_LEFT
        beq .left               ; the cursor keys move the cursor
        cmp #KEY_RIGHT
        beq .right              ; (right)
        cmp #KEY_UP
        beq .line_up            ; (up)
        cmp #KEY_DOWN
        beq .down               ; (down)
        jsr insert_record_key   ; any other key is kept,
        jsr insert_char         ; and typed into the text
        jmp .next_key           ; on to the next key
.literal
        jsr get_literal         ; the character
        jsr insert_record_literal ; kept,
        jsr insert_char         ; and typed into the text
        jmp .next_key           ; on to the next key
.return jsr insert_record_key   ; kept,
        jsr split_line          ; and the line split
        jmp .next_key           ; on to the next key
.backspace
        jsr insert_record_key   ; kept,
        jsr insert_backspace    ; and the character before the cursor deleted
        jmp .next_key           ; on to the next key
.left   lda cursor_col
        beq .moved_left         ; in column 0 already
        dec cursor_col
.moved_left
        lda #0                  ; after moving the cursor, a count cannot type
        sta insert_repeatable   ; the text again
        jmp .next_key           ; on to the next key
.right  lda cursor_col
        cmp LINE_BUF+IMAGE_LEN
        bcs .moved_right        ; at the end of the line already
        inc cursor_col
.moved_right
        lda #0                  ; after moving the cursor, a count cannot type
        sta insert_repeatable   ; the text again
        jmp .next_key           ; on to the next key
.line_up
        lda cursor_line
        ora cursor_line+1
        beq .next_key           ; on the first line: stay
        jsr change_end          ; the change to this line ends
        lda cursor_line         ; the line above
        bne .up_low             ; no borrow from the high byte
        dec cursor_line+1
.up_low dec cursor_line
        jmp .new_change         ; a new change begins there
.down
.below = scratch3               ; the line below (2 bytes)
        clc
        lda cursor_line
        adc #1
        sta .below
        lda cursor_line+1
        adc #0
        sta .below+1
        lda .below              ; is there one?
        cmp total_lines
        lda .below+1
        sbc total_lines+1
        bcc .go_down            ; yes
        jmp .next_key           ; no: on the last line, stay
.go_down
        jsr change_end          ; the change to this line ends
        lda .below              ; the line below
        sta cursor_line
        lda .below+1
        sta cursor_line+1
.new_change
        jsr begin_line_change   ; a new change, to this line
        lda #0                  ; after moving the cursor, a count cannot type
        sta insert_repeatable   ; the text again
        jmp .next_key           ; on to the next key
.escape lda insert_times        ; a count of 2 or more: type the text again
        cmp #2
        bcc .finish             ; no count
        lda insert_repeatable
        beq .finish             ; the text cannot be typed again
        dec insert_times        ; (it was typed once)
        ; queue the keys again, once for each more time
.queue_copy
        lda insert_repeat_prefix
        beq .queue_text         ; nothing before each copy
        jsr key_queue_add       ; (o, O: a RETURN before each)
.queue_text
        ldy #0
        ; queue the text's keys one by one
.queue_key
        cpy insert_len
        beq .copy_queued        ; all of them
        lda insert_text,y
        jsr key_queue_add       ; queue the key
        iny
        bne .queue_key          ; the next
.copy_queued
        dec insert_times
        bne .queue_copy         ; more copies
        lda #KEY_ESC            ; then ESC, to leave insert mode
        jsr key_queue_add       ; (queued)
        lda #1                  ; that ESC does not repeat again
        sta insert_times
        lda #0
        sta insert_repeatable
        jmp .next_key           ; take the queued keys
.finish jsr change_end          ; the change is complete
        lda #MODE_NORMAL
        sta mode
        lda cursor_col          ; the cursor back onto the last character typed
        beq .column_set         ; (in column 0 it stays)
        dec cursor_col
.column_set
        lda cursor_col
        sta want_col
        rts

; Keep the key typed (A) for a count to type again; A is kept. A key
; typed with CTRL-V that insert mode would act on is kept with a CTRL-V
; before it.
!zone insert_record
insert_record_literal
        cmp #KEY_ESC
        beq .special            ; ESC
        cmp #KEY_RETURN
        beq .special            ; RETURN
        cmp #KEY_DEL
        beq .special            ; DEL
        cmp #KEY_CTRL_V
        beq .special            ; CTRL-V
        cmp #KEY_LEFT
        beq .special            ; a cursor key
        cmp #KEY_RIGHT
        beq .special            ; (right)
        cmp #KEY_UP
        beq .special            ; (up)
        cmp #KEY_DOWN
        beq .special            ; (down)
        bne insert_record_key   ; an ordinary key (always taken)
.special
        pha                     ; (keeping the key)
        lda #KEY_CTRL_V
        jsr insert_record_key   ; a CTRL-V first
        pla
insert_record_key
        pha                     ; (keeping the key)
        lda insert_repeatable
        beq .done               ; the text cannot be typed again anyway
        ldx insert_len
        cpx #INSERT_MAX
        bcc .keep               ; there is room
        lda #0                  ; too many keys: the text cannot be typed again
        sta insert_repeatable
        beq .done               ; (always taken)
.keep   pla
        pha
        sta insert_text,x
        inc insert_len
.done   pla
        rts

; Type character A at the cursor: put it in (insert mode), or over the
; character there (replace mode; at the end of the line it goes in).
!zone insert_char
insert_char
.char = scratch3                ; the character
        sta .char
        lda mode
        cmp #MODE_REPLACE
        bne .insert             ; insert mode
        lda cursor_col
        cmp LINE_BUF+IMAGE_LEN
        bcs .insert             ; replace mode, at the end of the line
        tax                     ; replace mode: over the character there
        lda .char
        sta LINE_BUF+IMAGE_TEXT,x
        inc cursor_col
        jmp .changed            ; done
.insert lda LINE_BUF+IMAGE_LEN
        cmp #LINE_MAX
        bcs .full               ; the line is full
        ldx LINE_BUF+IMAGE_LEN
        ; make room: move the characters from the cursor on up by one,
        ; the last first
.move_up
        cpx cursor_col
        beq .room_made          ; all moved
        lda LINE_BUF+IMAGE_TEXT-1,x
        sta LINE_BUF+IMAGE_TEXT,x
        dex
        jmp .move_up            ; the one before
.room_made
        lda .char               ; the character in the room
        sta LINE_BUF+IMAGE_TEXT,x
        inc LINE_BUF+IMAGE_LEN
        inc cursor_col
.changed
        lda #1
        sta line_buf_dirty
        sta redraw_cursor
        rts
.full   ldx #<m_line_too_long
        ldy #>m_line_too_long
        jmp message_set         ; "line too long" (returning from there)

; DEL in insert mode: delete the character before the cursor; at the
; start of a line, join the line onto the one above (in replace mode,
; just move left).
!zone insert_backspace
insert_backspace
        lda cursor_col
        beq .join               ; at the start of the line: join
        lda mode
        cmp #MODE_REPLACE
        bne .delete             ; insert mode: delete
        dec cursor_col          ; replace mode: move left
        rts
.delete ldx cursor_col
        ; move the characters from the cursor on down by one
.move_down
        cpx LINE_BUF+IMAGE_LEN
        beq .moved              ; all moved
        lda LINE_BUF+IMAGE_TEXT,x
        sta LINE_BUF+IMAGE_TEXT-1,x
        inx
        bne .move_down          ; the next
.moved  dec LINE_BUF+IMAGE_LEN
        dec cursor_col
        lda #1
        sta line_buf_dirty
        sta redraw_cursor
        rts
.join   lda mode
        cmp #MODE_REPLACE
        bne .not_replacing      ; insert mode: join
        jmp .done               ; replace mode: nothing
.not_replacing
        lda cursor_line
        ora cursor_line+1
        bne .has_line_above     ; there is a line above
        jmp .done               ; on the first line: nothing
.has_line_above
        lda undo_valid
        bne .change_known       ; the change is known
        jmp .done               ; (no change begun: nothing)
.change_known
        lda cursor_line         ; does the change start at this line?
        cmp undo_line
        bne .join_lines         ; no: it covers the line above already
        lda cursor_line+1
        cmp undo_line+1
        bne .join_lines         ; no: it covers the line above already
        jsr extend_change_up    ; yes: it now starts at the line above
        bcs .done               ; not possible: the undo list is full
.join_lines
        sec                     ; will they fit into one line?
        lda cursor_line
        sbc #1
        sta line_no
        lda cursor_line+1
        sbc #0
        sta line_no+1
        jsr line_len            ; the length of the line above
        clc
        adc LINE_BUF+IMAGE_LEN
        bcs .too_long           ; (too long)
        cmp #LINE_MAX+1
        bcs .too_long           ; too long
        ldx #0
        ; keep this line in WORK_LINE_BUF, byte by byte
.keep_line
        lda LINE_BUF,x
        sta WORK_LINE_BUF,x
        inx
        cpx #IMAGE_SIZE
        bne .keep_line          ; the next byte
        lda #0
        sta line_buf_valid
        lda cursor_line         ; this line goes:
        sta line_no
        lda cursor_line+1
        sta line_no+1
        lda #1
        sta line_count
        lda #0
        sta line_count+1
        jsr free_range_records  ; its record is freed
        jsr index_delete        ; and it leaves the index
        lda cursor_line         ; the cursor to the line above
        bne .up_low             ; no borrow from the high byte
        dec cursor_line+1
.up_low dec cursor_line
        lda cursor_line
        sta line_no
        lda cursor_line+1
        sta line_no+1
        jsr line_buf_load       ; load it
        lda LINE_BUF+IMAGE_LEN  ; the cursor at its end
        sta cursor_col
        tax
        ldy #0
        ; append the kept line's text, byte by byte
.append_char
        cpy WORK_LINE_BUF+IMAGE_LEN
        beq .appended           ; all of it
        lda WORK_LINE_BUF+IMAGE_TEXT,y
        sta LINE_BUF+IMAGE_TEXT,x
        inx
        iny
        bne .append_char        ; the next
.appended
        stx LINE_BUF+IMAGE_LEN
        lda WORK_LINE_BUF+IMAGE_FLAGS ; the joined line takes the kept line's flags
        sta LINE_BUF+IMAGE_FLAGS
        lda #1
        sta line_buf_dirty
        lda #0
        sta redraw_from         ; redraw the whole screen
.done   rts
.too_long
        ldx #<m_line_too_long
        ldy #>m_line_too_long
        jmp message_set         ; "line too long" (returning from there)

; Make the change start one line further up (backspace joins a line onto
; the one above): undo keeps that line's record too. Returns with carry
; set if the undo list is full.
!zone extend_change_up
extend_change_up
        lda undo_old            ; is the undo list full?
        cmp #<UNDO_MAX
        lda undo_old+1
        sbc #>UNDO_MAX
        bcs .full               ; yes
        lda #<UNDO_LIST         ; make room at its start: move its entries
        sta move_src            ; up by one
        lda #>UNDO_LIST
        sta move_src+1
        lda #<(UNDO_LIST+ENTRY_SIZE)
        sta move_dst
        lda #>(UNDO_LIST+ENTRY_SIZE)
        sta move_dst+1
        lda undo_old
        asl
        sta move_len
        lda undo_old+1
        rol
        sta move_len+1
        lda undo_line           ; the change starts a line further up
        bne .low_byte           ; no borrow from the high byte
        dec undo_line+1
.low_byte
        dec undo_line
        lda undo_line
        sta line_no
        lda undo_line+1
        sta line_no+1
        jsr get_line_rec        ; that line's record
        jsr hidden_ram_on       ; (the undo list is under the I/O chips)
        jsr move_bwd            ; (moved)
        lda rec_no              ; is the first that undo keeps
        sta UNDO_LIST
        lda rec_no+1            ; (with its "more records" bit)
        ora rec_multi
        sta UNDO_LIST+1
        jsr hidden_ram_off      ; (the KERNAL and I/O back)
        inc undo_old            ; one more
        bne .done               ; no carry into the high byte
        inc undo_old+1
.done   clc                     ; report: done
        rts
.full   sec                     ; report: the undo list is full
        rts

; RETURN in insert mode: split the line at the cursor; the cursor goes
; to the start of the new line.
!zone split_line
split_line
        jsr check_room_for_line ; can the text take another line?
        bcs .done               ; no
        ldx cursor_col
        ldy #0
        ; the text from the cursor on goes to WORK_LINE_BUF, byte by byte
.copy_rest
        cpx LINE_BUF+IMAGE_LEN
        beq .copied             ; all of it
        lda LINE_BUF+IMAGE_TEXT,x
        sta WORK_LINE_BUF+IMAGE_TEXT,y
        inx
        iny
        bne .copy_rest          ; the next
.copied sty WORK_LINE_BUF+IMAGE_LEN
        lda LINE_BUF+IMAGE_FLAGS ; the new line takes the flags
        sta WORK_LINE_BUF+IMAGE_FLAGS
        lda cursor_col          ; this line ends at the cursor,
        sta LINE_BUF+IMAGE_LEN
        lda #0                  ; with a RETURN after it
        sta LINE_BUF+IMAGE_FLAGS
        lda #1
        sta line_buf_dirty
        jsr line_buf_commit     ; (written back)
        clc                     ; the new line comes after it
        lda cursor_line
        adc #1
        sta line_no
        sta cursor_line
        lda cursor_line+1
        adc #0
        sta line_no+1
        sta cursor_line+1
        lda #1
        sta line_count
        lda #0
        sta line_count+1
        sta line_buf_valid
        jsr index_insert        ; (made)
        lda cursor_line         ; and is in LINE_BUF now
        sta line_buf_line
        lda cursor_line+1
        sta line_buf_line+1
        ldx #0
        ; copy it from WORK_LINE_BUF, byte by byte
.copy_line
        lda WORK_LINE_BUF,x
        sta LINE_BUF,x
        inx
        cpx #IMAGE_SIZE
        bne .copy_line          ; the next
        lda #1
        sta line_buf_valid
        sta line_buf_dirty
        lda #0
        sta cursor_col
        sta redraw_from         ; redraw the whole screen
.done   rts

; Some tables live in RAM that is hidden under the ROMs and the I/O
; chips: the yank register and the chains' record lists under the
; KERNAL ROM, the undo list and the free record stack under the I/O
; chips (see YANK_BUF, UNDO_LIST). hidden_ram_on switches the ROMs and
; the I/O chips out, with interrupts off (their handler is in the ROM),
; so that all of that RAM can be read and written; hidden_ram_off
; switches them back in. Nothing between the two may call the KERNAL or
; touch the I/O chips. (Writes reach the RAM under the KERNAL even with
; the ROM in; those under the I/O chips do not.) A is changed.
!zone hidden_ram
hidden_ram_on
        sei
        lda #MEMORY_ALL_RAM
        sta CPU_PORT
        rts
hidden_ram_off
        lda #MEMORY_KERNAL_IO
        sta CPU_PORT
        cli
        rts
