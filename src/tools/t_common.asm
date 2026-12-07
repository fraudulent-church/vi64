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
; Shared routines for SLICE and SPLICE (assembled after each program's
; own source, so they follow its code in memory).
;
; File names are typed as in vi64: the drive the program was loaded
; from, "#9 name" for another drive, "3:name" or "//dir/:name" for a
; partition or path. Files are written with "@:" (replace).
;
; Two places: the whole file (file number 0) and its parts (file numbers
; 1 to 99) can be on different drives, partitions or paths. A place is a
; drive number, the logical file of that drive's command channel and a
; prefix (file_place, parts_place). select_file and select_place copy
; one of them into the current place (device, command_file, prefix_len,
; prefix), which every drive routine uses. Each drive gets one command
; channel: logical file 15 for the whole file's drive, 14 for the parts'
; drive when that is another drive.
;
; vi64 caches (NAME.vr, or 10 characters + "~" + hash + ".vr" for long
; names) are checked first: a cache with unsaved edits stops the run
; before anything is written; a clean cache of a file that is replaced
; or deleted is deleted too, so that vi64 builds a fresh one from the new
; text instead of showing the old one.
;
; Shared work bytes (scratch_...) are only used through local names
; that say what they hold in the routine at hand.
;======================================================================

;---------------------------------------------------------------- output
; Print a message: X/Y = the address of its text, which ends with a 0.
!zone print
print   stx string_ptr
        sty string_ptr+1
        ldy #0
        ; print character by character up to the 0 that ends the message
.next_char
        lda (string_ptr),y
        beq .done               ; the end of the message
        jsr KERNAL_CHROUT       ; ROM: show the character
        iny
        bne .next_char          ; on to the next character
.done   rts

; Start a new line on the screen.
newline lda #PET_RETURN
        jmp KERNAL_CHROUT       ; ROM: print the RETURN (and return from there)

; Print one blank.
space   lda #PET_SPACE
        jmp KERNAL_CHROUT       ; ROM: print the blank (and return from there)

; Print a text that has no 0 at its end (a name, the drive status):
; A = its length, string_ptr = its address.
!zone print_bytes
print_bytes
.count = scratch_b              ; how many characters to print
        sta .count
        ldy #0
        ; print character by character until all are printed
.next_char
        cpy .count
        beq .done               ; all printed
        lda (string_ptr),y
        jsr KERNAL_CHROUT       ; ROM: show the character
        iny
        bne .next_char          ; on to the next character
.done   rts

; Print the whole file's name.
print_file_name
        lda #<file_name
        sta string_ptr
        lda #>file_name
        sta string_ptr+1
        lda file_name_len
        jmp print_bytes         ; print it (and return from there)

; Print the name in cur_name (the file or part being worked on).
print_cur_name
        lda #<cur_name
        sta string_ptr
        lda #>cur_name
        sta string_ptr+1
        lda cur_name_len
        jmp print_bytes         ; print it (and return from there)

; Print the drive's last status message on a line of its own.
print_drive_status
        lda #<drive_status
        sta string_ptr
        lda #>drive_status
        sta string_ptr+1
        lda drive_status_len
        jsr print_bytes         ; print the message
        jmp newline             ; and end the line (returning from there)

; Print the 24-bit number in "number" in decimal, at least A characters
; wide (blanks are added on the left). The number is used up.
!zone print_number
print_number
.width       = print_width
.digit_seen  = scratch_d        ; a digit other than a leading 0 was found
.digit_count = scratch_b        ; digits worked out so far
.digit       = scratch_a        ; the digit being worked out
.remainder   = scratch_word     ; the number minus the power of ten
.entry_size  = 3                ; each power of ten takes 3 bytes
        sta .width
        lda #0
        sta .digit_seen
        sta .digit_count
        ldy #0                  ; start with the largest power of ten
        ; work out one digit for each power of ten, largest first
.next_power
        lda #0
        sta .digit
        ; the digit is how often the power fits: take it away while it does
.subtract
        lda number
        sec
        sbc powers_of_ten,y
        sta .remainder
        lda number+1
        sbc powers_of_ten+1,y
        sta .remainder+1
        lda number+2
        sbc powers_of_ten+2,y
        bcc .digit_found        ; it no longer fits: the digit is complete
        sta number+2
        lda .remainder+1
        sta number+1
        lda .remainder
        sta number
        inc .digit
        bne .subtract           ; try the same power again
.digit_found
        ldx .digit_count
        lda .digit
        ora .digit_seen
        bne .keep_digit         ; not a leading zero: keep the digit
        cpy #.entry_size*(NUMBER_DIGITS-1)
        beq .keep_digit         ; the last digit is shown even when it is 0
        lda #0                  ; a leading zero: mark the place as empty
        beq .store_digit        ; (always taken) store the mark
.keep_digit
        lda #1
        sta .digit_seen
        lda .digit
        ora #PET_ZERO           ; the digit as a character
.store_digit
        sta number_digits,x
        inc .digit_count
        iny                     ; on to the next power of ten
        iny
        iny
        cpy #.entry_size*NUMBER_DIGITS
        bne .next_power         ; more powers of ten to go
        ldx #0
        ; pass over the places marked as leading zeros
.skip_zero
        lda number_digits,x
        bne .first_digit        ; the first digit to print
        inx
        bne .skip_zero          ; look at the next place
.first_digit
        stx .remainder          ; (how many places were passed over)
        lda #NUMBER_DIGITS      ; how many digits will be printed
        sec
        sbc .remainder
        ; print blanks until the number will fill the width asked for
.pad    cmp .width
        bcs .print_digits       ; wide enough: print the digits
        pha
        jsr space               ; one blank more
        pla
        clc
        adc #1
        bne .pad                ; (always taken) check the width again
        ; print the digits one by one
.print_digits
        lda number_digits,x
        jsr KERNAL_CHROUT       ; ROM: show the digit
        inx
        cpx #NUMBER_DIGITS
        bne .print_digits       ; more digits to print
        rts

; The powers of ten from 10,000,000 down to 1 for print_number, three
; bytes each, lowest byte first.
powers_of_ten
        !byte <10000000, >10000000, 10000000 >> 16
        !byte <1000000, >1000000, 1000000 >> 16
        !byte <100000, >100000, 100000 >> 16
        !byte <10000, >10000, 10000 >> 16
        !byte <1000, >1000, 1000 >> 16
        !byte <100, >100, 100 >> 16
        !byte <10, >10, 10 >> 16
        !byte <1, >1, 1 >> 16

; Print the number in A (0 to 255) in decimal.
print_byte_value
        sta number
        lda #0
        sta number+1
        sta number+2
        jmp print_number        ; print it; the 0 just loaded also means "no minimum width"

; Print a 3-byte counter: X/Y = its address.
!zone print_counter
print_counter
        stx string_ptr
        sty string_ptr+1
        ldy #2
        ; copy the counter's three bytes into "number", highest first
.copy   lda (string_ptr),y
        sta number,y
        dey
        bpl .copy               ; until all three are copied
        lda #0                  ; no minimum width
        jmp print_number        ; print it (and return from there)

;---------------------------------------------------------------- input
; Let the user type a line into input_buf, at most X characters, with a
; blinking cursor. DEL deletes the last character, RETURN ends the line
; and the back-arrow key cancels it. Returns with carry set if cancelled.
!zone read_line
read_line
        stx input_max
        lda #0
        sta input_len
        ; act on one key after another until RETURN or the back-arrow
.show_cursor
        lda #0
        sta CURSOR_BLINK_OFF    ; let the KERNAL blink the cursor
.wait_key                       ; poll the keyboard until a key arrives
        jsr KERNAL_GETIN        ; ROM: take a key from the keyboard buffer
        cmp #0
        beq .wait_key           ; no key yet: keep waiting
        pha
        jsr hide_cursor         ; so that the screen can be changed
        pla
        cmp #PET_RETURN
        beq .finished           ; RETURN ends the line
        cmp #KEY_BACK_ARROW
        beq .cancelled          ; the back-arrow cancels it
        cmp #PET_DEL
        bne .character          ; not DEL: perhaps a character to add
        lda input_len
        beq .show_cursor        ; nothing to delete: wait for the next key
        dec input_len
        lda #PET_DEL
        jsr KERNAL_CHROUT       ; ROM: take the character off the screen too
        jmp .show_cursor        ; wait for the next key
.character
        cmp #PET_SPACE
        bcc .show_cursor        ; a control code: ignore it
        cmp #PET_CONTROLS_HI
        bcc .printable          ; an ordinary character
        cmp #PET_PRINTABLE_HI
        bcc .show_cursor        ; one of the other control codes: ignore it
.printable
        ldx input_len
        cpx input_max
        bcs .show_cursor        ; the line is full: ignore the key
        sta input_buf,x
        inc input_len
        jsr KERNAL_CHROUT       ; ROM: show the character
        jmp .show_cursor        ; wait for the next key
.cancelled
        lda #0                  ; nothing typed counts
        sta input_len
        jsr newline             ; move below the line
        sec                     ; report: cancelled
        rts
.finished
        jsr newline             ; move below the line
        clc                     ; report: a line was typed
        rts

; Stop the cursor blinking and put back the character it was covering,
; so that what is printed next is not mixed up with the cursor.
!zone hide_cursor
hide_cursor
        sei                     ; keep the KERNAL's blinking out while we do this
        lda #1
        sta CURSOR_BLINK_OFF    ; no more blinking
        lda CURSOR_IS_SHOWN
        beq .interrupts_on      ; the cursor is not drawn: nothing to put back
        lda #0
        sta CURSOR_IS_SHOWN
        lda CHAR_UNDER_CURSOR
        ldy CURSOR_COLUMN
        sta (CURSOR_LINE_PTR),y ; the character is back on the screen
.interrupts_on
        cli
        rts

; Wait for Y or N (with or without SHIFT), show the answer and end the
; line. The back-arrow key and RUN/STOP count as N. Returns with carry
; set for yes.
!zone ask_yes_no
ask_yes_no
        lda #0
        sta CURSOR_BLINK_OFF    ; let the KERNAL blink the cursor
        ; take keys until one of them answers the question
.wait_key
        jsr KERNAL_GETIN        ; ROM: take a key from the keyboard buffer
        cmp #PET_LETTER_Y
        beq .answer_yes         ; y
        cmp #PET_SHIFTED_Y
        beq .answer_yes         ; Y
        cmp #PET_LETTER_N
        beq .answer_no          ; n
        cmp #PET_SHIFTED_N
        beq .answer_no          ; N
        cmp #KEY_BACK_ARROW
        beq .answer_no          ; the back-arrow means no
        cmp #KEY_RUN_STOP
        beq .answer_no          ; RUN/STOP means no
        jmp .wait_key           ; any other key, or none: keep waiting
.answer_yes
        jsr hide_cursor         ; clear the cursor before printing
        lda #PET_LETTER_Y
        jsr KERNAL_CHROUT       ; ROM: show the answer
        jsr newline             ; and end the line
        sec                     ; report: yes
        rts
.answer_no
        jsr hide_cursor         ; clear the cursor before printing
        lda #PET_LETTER_N
        jsr KERNAL_CHROUT       ; ROM: show the answer
        jsr newline             ; and end the line
        clc                     ; report: no
        rts

; Move X past blanks in the typed line (it stops at the line's end).
!zone skip_blanks
skip_blanks
        ; look at one character after another until one is not a blank
.next_char
        cpx input_len
        bcs .done               ; the end of the line
        lda input_buf,x
        cmp #PET_SPACE
        bne .done               ; not a blank: stop here
        inx
        bne .next_char          ; check the next character
.done   rts

; Split the typed line into [#drive] [prefix:]name.
; Returns with carry set for a bad entry (the reason is printed).
; Otherwise A = 0 for an empty line, or A = 1 and: "device" is the drive
; if one was typed (device_given is then set), prefix/prefix_len hold the
; prefix up to and including its ':', and parts_name/parts_name_len hold
; the name. The name is empty for "#9" alone, and for a prefix alone when
; name_optional is set.
!zone parse_file_spec
parse_file_spec
.drive        = scratch_word    ; the drive number being read
.drive_digits = scratch_b
.digit        = scratch_a
.max_digits   = 2               ; drive numbers have one or two digits
.name_start   = scratch_word    ; where the prefix or name begins
.colon_at     = scratch_word+1  ; where the last ':' is
        lda #0
        sta device_given
        sta prefix_len
        ldx #0
        jsr skip_blanks         ; skip blanks at the start
        cpx input_len
        bne .not_empty          ; something was typed
        lda #0                  ; report: an empty line
        clc
        rts
.not_empty
        lda input_buf,x
        cmp #PET_HASH
        bne .name               ; no "#": no drive number
        inx
        lda #0
        sta .drive
        sta .drive_digits
        ; read the digits of the drive number
.drive_digit
        cpx input_len
        beq .drive_end          ; the end of the line
        lda input_buf,x
        sec
        sbc #PET_ZERO
        cmp #DIGITS_IN_BASE
        bcs .drive_end          ; not a digit: the number has ended
        ldy .drive_digits
        cpy #.max_digits
        bcs .bad_drive          ; a third digit: there is no such drive
        sta .digit
        lda .drive              ; drive = drive * 10 + digit
        asl
        asl
        adc .drive
        asl
        adc .digit
        sta .drive
        inc .drive_digits
        inx
        bne .drive_digit        ; on to the next character
.drive_end
        lda .drive_digits
        beq .bad_drive          ; "#" without a number
        lda .drive
        cmp #DRIVE_FIRST
        bcc .bad_drive          ; below 8: not a disk drive
        cmp #DRIVE_LAST+1
        bcs .bad_drive          ; above 30: not a disk drive
        sta device
        sta device_given
        jsr skip_blanks         ; skip blanks after the number
        cpx input_len
        bne .name               ; a name follows
        lda #0                  ; "#9" alone: a drive but no name
        sta parts_name_len
        lda #1                  ; report: something was typed
        clc
        rts
.bad_drive
        ldx #<m_bad_drive
        ldy #>m_bad_drive
        jsr print               ; say which drive numbers there are
        sec                     ; report: a bad entry
        rts
.name   stx .name_start
        lda #NO_COLON
        sta .colon_at
        ; find the last ':' - everything up to it is the prefix
.find_colon
        cpx input_len
        beq .colon_found        ; the end of the line
        lda input_buf,x
        cmp #PET_COLON
        bne .next_char          ; not a ':'
        stx .colon_at
.next_char
        inx
        bne .find_colon         ; look at the next character
.colon_found
        lda #0
        sta prefix_len
        ldx .name_start
        lda .colon_at
        cmp #NO_COLON
        beq .no_prefix          ; no ':', so no prefix
        inc .colon_at           ; the prefix ends just after the ':'
        ; copy the prefix, its ':' included
.copy_prefix
        cpx .colon_at
        beq .no_prefix          ; the whole prefix is copied
        ldy prefix_len
        cpy #PREFIX_MAX
        bcs .bad_name           ; the prefix is too long
        lda input_buf,x
        sta prefix,y
        inc prefix_len
        inx
        bne .copy_prefix        ; next character of the prefix
.no_prefix
        lda #0
        sta parts_name_len
        ; copy the name, checking each character: , * ? = and quotes
        ; mean something to the drive, so a name cannot contain them
.copy_name
        cpx input_len
        beq .name_done          ; the end of the line
        lda input_buf,x
        cmp #PET_COMMA
        beq .bad_name           ; a comma
        cmp #PET_STAR
        beq .bad_name           ; a star
        cmp #PET_QUESTION
        beq .bad_name           ; a question mark
        cmp #PET_EQUALS
        beq .bad_name           ; an equals sign
        cmp #PET_QUOTE
        beq .bad_name           ; a quote
        ldy parts_name_len
        cpy name_max
        bcs .bad_name           ; the name is too long
        sta parts_name,y
        inc parts_name_len
        inx
        bne .copy_name          ; next character of the name
.name_done
        lda parts_name_len
        ora name_optional
        beq .bad_name           ; there is no name, and one is needed
        lda #1                  ; report: something was typed
        clc
        rts
.bad_name
        ldx #<m_bad_name
        ldy #>m_bad_name
        jsr print               ; say what a name may contain
        sec                     ; report: a bad entry
        rts

;---------------------------------------------------------------- names and commands
; The text sent to the drive (a file name for OPEN, or a command) is
; built in dos_text, piece by piece.

; Start a new text.
dos_text_clear
        lda #0
        sta dos_text_len
        rts

; Add the character in A to it.
dos_text_add
        ldx dos_text_len
        sta dos_text,x
        inc dos_text_len
        rts

; Add a string that ends with a 0: X/Y = its address.
!zone dos_text_add_string
dos_text_add_string
        stx string_ptr
        sty string_ptr+1
        ldy #0
        ; add one character after another up to the 0 that ends the string
.next_char
        lda (string_ptr),y
        beq .done               ; the end of the string
        jsr dos_text_add        ; add the character
        iny
        bne .next_char          ; on to the next one
.done   rts

; Add the prefix as it was typed (it may be empty).
!zone dos_text_add_prefix
dos_text_add_prefix
        ldy #0
        ; copy it character by character
.next_char
        cpy prefix_len
        beq .done               ; all copied
        lda prefix,y
        jsr dos_text_add        ; add the character
        iny
        bne .next_char          ; on to the next one
.done   rts

; Add the prefix, or a ':' when there is none: after "@", "$", "S" or
; "R" the drive wants a ':' before the name.
dos_text_add_prefix_colon
        lda prefix_len
        bne dos_text_add_prefix ; there is a prefix: it already ends with ':'
        lda #PET_COLON
        jmp dos_text_add        ; add a ':' alone (and return from there)

; Add the name in cur_name.
!zone dos_text_add_name
dos_text_add_name
        ldy #0
        ; copy it character by character
.next_char
        cpy cur_name_len
        beq .done               ; all copied
        lda cur_name,y
        jsr dos_text_add        ; add the character
        iny
        bne .next_char          ; on to the next one
.done   rts

; Add the vi64 cache name in cache_name.
!zone dos_text_add_cache_name
dos_text_add_cache_name
        ldy #0
        ; copy it character by character
.next_char
        cpy cache_name_len
        beq .done               ; all copied
        lda cache_name,y
        jsr dos_text_add        ; add the character
        iny
        bne .next_char          ; on to the next one
.done   rts

; Make the name of file X in cur_name: for X = 0 the whole file's name,
; for X = 1 to 99 the parts' name followed by two digits (01 to 99).
!zone make_name
make_name
        txa
        bne .part               ; a part
        tay
        ; the whole file: copy its name character by character
.copy_file_name
        cpy file_name_len
        beq .file_name_done     ; all copied
        lda file_name,y
        sta cur_name,y
        iny
        bne .copy_file_name     ; next character
.file_name_done
        sty cur_name_len
        rts
.part   ldy #0
        ; a part: copy the parts' name character by character
.copy_parts_name
        cpy parts_name_len
        beq .parts_name_done    ; all copied
        lda parts_name,y
        sta cur_name,y
        iny
        bne .copy_parts_name    ; next character
.parts_name_done
        sty cur_name_len
        txa
        beq .done               ; no number to add (cannot happen for a part)
        ldy #PET_ZERO-1         ; the tens digit, counted as a character
        sec
        ; take 10 away until it no longer fits, counting the tens
.count_tens
        iny
        sbc #DIGITS_IN_BASE
        bcs .count_tens         ; 10 fitted once more
        adc #DIGITS_IN_BASE+PET_ZERO ; what is left is the units digit, as a character
        pha
        tya                     ; the tens digit
        ldy cur_name_len
        sta cur_name,y
        pla                     ; the units digit
        sta cur_name+1,y
        iny
        iny
        sty cur_name_len
.done   rts

; Make vi64's cache name for the name in cur_name, in cache_name: the
; name and ".vr"; for names of 14 characters or more, the first 10
; characters, "~", two hex digits of a hash of the whole name, and ".vr".
; (vi64 names its caches exactly this way.)
!zone make_cache_name
make_cache_name
.hash = scratch_word
        lda cur_name_len
        cmp #CACHE_HASHED_LEN
        bcs .long_name          ; a long name: hashed
        ldx #0
        ; a short name: copy it whole, character by character
.copy_short
        cpx cur_name_len
        beq .add_suffix         ; all copied: add ".vr"
        lda cur_name,x
        sta cache_name,x
        inx
        bne .copy_short         ; next character
.long_name
        lda #0                  ; the hash of the whole name, made as vi64 makes it
        sta .hash
        ldx #0
        ; for each character: rotate the hash left and mix the character in
.hash_char
        lda .hash
        asl
        adc #0
        eor cur_name,x
        sta .hash
        inx
        cpx cur_name_len
        bne .hash_char          ; more characters to mix in
        ldx #0
        ; copy the first 10 characters, one by one
.copy_start
        lda cur_name,x
        sta cache_name,x
        inx
        cpx #CACHE_HASH_KEEP
        bne .copy_start         ; more characters to copy
        lda #PET_TILDE
        sta cache_name,x
        inx
        lda .hash               ; the first hex digit of the hash
        lsr
        lsr
        lsr
        lsr
        jsr hex_digit           ; as a character
        sta cache_name,x
        inx
        lda .hash               ; and the second
        and #%00001111
        jsr hex_digit           ; as a character
        sta cache_name,x
        inx
.add_suffix
        lda #PET_DOT            ; ".vr"
        sta cache_name,x
        lda #PET_LETTER_V
        sta cache_name+1,x
        lda #PET_LETTER_R
        sta cache_name+2,x
        inx
        inx
        inx
        stx cache_name_len
        rts

; Turn A (0 to 15) into a hex digit character: 0 to 9, then A to F.
!zone hex_digit
hex_digit
        cmp #DIGITS_IN_BASE
        bcc .decimal            ; 0 to 9
        adc #PET_LETTER_A-DIGITS_IN_BASE-1 ; 10 to 15 become A to F (the carry adds the 1)
        rts
.decimal
        ora #PET_ZERO           ; 0 to 9 become "0" to "9"
        rts

;---------------------------------------------------------------- places
; Make the name of file X (0 = the whole file, 1 to 99 = a part) in
; cur_name, and make its place the current place.
select_file
        jsr make_name           ; the name; then on into select_place
; Make the place of file X the current place: the whole file's place for
; X = 0, the parts' place otherwise.
!zone select_place
select_place
        ldy #PLACE_SIZE-1
        txa
        bne .copy_parts_place   ; a part
        ; copy the whole file's place, byte by byte
.copy_file_place
        lda file_place,y
        sta device,y
        dey
        bpl .copy_file_place    ; until all bytes are copied
        rts
        ; copy the parts' place, byte by byte
.copy_parts_place
        lda parts_place,y
        sta device,y
        dey
        bpl .copy_parts_place   ; until all bytes are copied
        rts

; Keep the current place as the whole file's place (X = 0) or as the
; parts' place (X > 0).
!zone save_place
save_place
        ldy #PLACE_SIZE-1
        txa
        bne .copy_parts_place   ; it is the parts' place
        ; copy it to the whole file's place, byte by byte
.copy_file_place
        lda device,y
        sta file_place,y
        dey
        bpl .copy_file_place    ; until all bytes are copied
        rts
        ; copy it to the parts' place, byte by byte
.copy_parts_place
        lda device,y
        sta parts_place,y
        dey
        bpl .copy_parts_place   ; until all bytes are copied
        rts

;---------------------------------------------------------------- drive
; Open logical file A on the current drive with the name in dos_text.
; The logical file number is also the secondary address, except for the
; directory, which must use 0. Returns with carry set on any error,
; after printing the drive's message (the file is then closed).
!zone open_file
open_file
        jsr open_file_quietly   ; try to open it
        bcc .done               ; it is open
        lda drive_status_len
        beq .no_answer          ; the drive did not answer at all
        jsr print_drive_status  ; show the drive's error message
        sec                     ; report: not open
        rts
.no_answer
        ldx #<m_no_device
        ldy #>m_no_device
        jsr print               ; say that there is no such drive
        sec                     ; report: not open
.done   rts

; The same, without printing anything; drive_status_len is 0 if the
; drive did not answer.
!zone open_file_quietly
open_file_quietly
        sta open_file_no
        ldy open_file_no
        cpy #LF_DIR
        bne .secondary_set      ; not the directory: the number is the secondary address
        ldy #SA_DIRECTORY
.secondary_set
        sty open_secondary
        lda dos_text_len
        ldx #<dos_text
        ldy #>dos_text
        jsr KERNAL_SETNAM       ; ROM: the name to open with
        lda open_file_no
        ldx device
        ldy open_secondary
        jsr KERNAL_SETLFS       ; ROM: file number, drive and secondary address
        jsr KERNAL_OPEN         ; ROM: open the file
        bcs .no_answer          ; the KERNAL refused (no such drive, too many files)
        jsr read_drive_status   ; ask the drive how it went
        bcs .no_answer          ; the drive did not answer
        cmp #DOS_FIRST_ERROR
        bcs .failed             ; the drive reports an error
        clc                     ; report: open
        rts
.no_answer
        lda #0                  ; there is no drive message to show
        sta drive_status_len
.failed lda open_file_no
        jsr KERNAL_CLOSE        ; ROM: close the file again
        sec                     ; report: not open
        rts

; (Re)open the command channel of the current drive as logical file
; command_file. Returns with carry set, after a message, if no drive
; answers.
!zone open_command_channel
open_command_channel
        lda command_file
        jsr KERNAL_CLOSE        ; ROM: close it first, in case it is open
        lda #0
        jsr KERNAL_SETNAM       ; ROM: the command channel is opened without a name
        lda command_file
        ldx device
        ldy #SA_COMMAND
        jsr KERNAL_SETLFS       ; ROM: the command channel of this drive
        jsr KERNAL_OPEN         ; ROM: open it
        bcs .failed             ; the KERNAL refused
        jsr read_drive_status   ; is a drive there?
        bcs .failed             ; no answer
        clc                     ; report: open
        rts
.failed lda command_file
        jsr KERNAL_CLOSE        ; ROM: do not leave it half open
        ldx #<m_no_device
        ldy #>m_no_device
        jsr print               ; say that there is no such drive
        sec                     ; report: no drive
        rts

; Read the drive's status message from its command channel into
; drive_status/drive_status_len. Returns the status number in A (0 = OK,
; 20 and above = an error), or carry set if the drive did not answer.
!zone read_drive_status
read_drive_status
.tens       = scratch_word      ; the first digit times 2, then times 10
.number_len = 2                 ; the message starts with a two-digit number
        lda #0
        sta drive_status_len
        ldx command_file
        jsr KERNAL_CHKIN        ; ROM: read from the command channel
        bcs .no_answer          ; the channel is not open, or no drive
        lda #0
        sta IO_STATUS
        ; read the message up to its RETURN, keeping what fits
.next_char
        jsr KERNAL_CHRIN        ; ROM: read one character
        cmp #PET_RETURN
        beq .message_read       ; the end of the message
        ldx drive_status_len
        cpx #STATUS_TEXT_MAX
        bcs .check_status       ; no room left: drop the character
        sta drive_status,x
        inc drive_status_len
.check_status
        lda IO_STATUS
        beq .next_char          ; no end and no error yet: read on
.message_read
        jsr KERNAL_CLRCHN       ; ROM: back to the keyboard
        lda IO_STATUS
        and #IO_ERRORS
        bne .silent             ; the drive did not answer
        lda drive_status_len
        cmp #.number_len
        bcc .silent             ; too short to hold a status number
        lda drive_status        ; the number: first digit * 10 + second digit
        sec
        sbc #PET_ZERO
        asl
        sta .tens
        asl
        asl
        adc .tens
        sta .tens
        lda drive_status+1
        sec
        sbc #PET_ZERO
        clc
        adc .tens
        clc                     ; report: the drive answered
        rts
.no_answer
        jsr KERNAL_CLRCHN       ; ROM: back to the keyboard
.silent lda #0                  ; there is no message to show
        sta drive_status_len
        sec                     ; report: no answer
        rts

; Send the text in dos_text to the current drive as a command, then read
; its answer: A = the status number (see read_drive_status).
!zone send_command
send_command
        ldx command_file
        jsr KERNAL_CHKOUT       ; ROM: write to the command channel
        bcs .sent               ; not possible: just read the status
        ldx #0
        ; send the command character by character
.next_char
        cpx dos_text_len
        beq .sent               ; all sent
        lda dos_text,x
        jsr KERNAL_CHROUT       ; ROM: send one character
        inx
        bne .next_char          ; on to the next one
.sent   jsr KERNAL_CLRCHN       ; ROM: done writing; the drive carries out the command now
        jmp read_drive_status   ; and says how it went (returning from there)

; Delete (scratch) the file named in cur_name (carry clear), or its vi64
; cache named in cache_name (carry set), in the current place.
; A = the drive's status number.
!zone delete_file
delete_file
        php                     ; keep the choice for later
        jsr dos_text_clear      ; build "S" + prefix (or ":") + name
        lda #DOS_SCRATCH
        jsr dos_text_add        ; the delete command
        jsr dos_text_add_prefix_colon ; where the file is
        plp
        bcs .cache              ; the cache was asked for
        jsr dos_text_add_name   ; the file's name
        jmp send_command        ; send it (and return from there)
.cache  jsr dos_text_add_cache_name ; the cache's name
        jmp send_command        ; send it (and return from there)

; Close every file these programs may have open (closing one that is not
; open does no harm). The command channels go last: closing a drive's
; command channel closes all its other channels too.
close_all_files
        jsr KERNAL_CLRCHN       ; ROM: back to keyboard and screen
        lda #LF_SRC
        jsr KERNAL_CLOSE        ; ROM: the file being read
        lda #LF_DST
        jsr KERNAL_CLOSE        ; ROM: the file being written
        lda #LF_REL
        jsr KERNAL_CLOSE        ; ROM: a vi64 cache being looked at
        lda #LF_DIR
        jsr KERNAL_CLOSE        ; ROM: the directory
        lda #LF_CMD2
        jsr KERNAL_CLOSE        ; ROM: the parts' drive's command channel
        lda #LF_CMD
        jmp KERNAL_CLOSE        ; ROM: the file's drive's command channel (and return)

;---------------------------------------------------------------- directory
; Look in a directory for the files this run is about.
; In the whole file's place (scanning_parts = 0): does the file exist as
; a SEQ file (seq_exists+0, and file_blocks = its size), and has it a
; vi64 cache (cache_exists+0)? In the parts' place (scanning_parts = 1):
; the same for each part 01 to 99. Only names that start like ours are
; listed: "$" + prefix + the first 10 characters of the name + "*" (the
; cache name of a long name starts with those same 10 characters).
; Returns with carry set if the directory cannot be read (the reason is
; printed).
!zone scan_directory
scan_directory
.header_skipped = scratch_d     ; the first line (the disk's name) is passed
.link_low       = scratch_word  ; first byte of a line's link
.pattern_len    = scratch_c     ; how many name characters go in the pattern
        lda #0
        ldx scanning_parts
        bne .forget_parts       ; looking for the parts
        sta seq_exists          ; the whole file: forget what was known
        sta cache_exists
        sta cache_to_delete
        sta file_blocks
        sta file_blocks+1
        jsr select_place        ; look in the whole file's place
        lda #<file_name         ; for the whole file's name
        sta string_ptr
        lda #>file_name
        sta string_ptr+1
        lda file_name_len
        bne .pattern            ; (always taken: a name is never empty)
.forget_parts
        ldx #MAX_PARTS
        ; forget what was known about each part, from 99 down to 1
.forget_part
        sta seq_exists,x
        sta cache_exists,x
        sta cache_to_delete,x
        dex
        bne .forget_part        ; more parts to forget
        inx                     ; part 1: stands for all the parts
        jsr select_place        ; look in the parts' place
        lda #<parts_name        ; for the parts' name
        sta string_ptr
        lda #>parts_name
        sta string_ptr+1
        lda parts_name_len
.pattern
        cmp #CACHE_HASH_KEEP
        bcc .short_name         ; shorter than 10: all of it goes in
        lda #CACHE_HASH_KEEP    ; otherwise its first 10 characters
.short_name
        sta .pattern_len
        jsr dos_text_clear      ; build the directory pattern
        lda #DOS_DIRECTORY
        jsr dos_text_add        ; "$"
        jsr dos_text_add_prefix_colon ; where to look
        ldy #0
        ; add the start of the name, character by character
.add_name_char
        cpy .pattern_len
        beq .add_wildcard       ; all added
        lda (string_ptr),y
        jsr dos_text_add        ; add the character
        iny
        bne .add_name_char      ; next character
.add_wildcard
        lda #DOS_WILDCARD
        jsr dos_text_add        ; "*": any name that starts this way
        lda #LF_DIR
        jsr open_file           ; open the directory listing
        bcc .read_listing       ; it is open
        rts                     ; it is not: report that (the reason is printed)
.read_listing
        ldx #LF_DIR
        jsr KERNAL_CHKIN        ; ROM: read from the directory
        lda #0
        sta IO_STATUS
        sta .header_skipped
        jsr KERNAL_CHRIN        ; ROM: skip the listing's load address
        jsr KERNAL_CHRIN        ; ROM: (its second byte)
        ; read the listing line by line. A line is: a link (two bytes,
        ; both 0 after the last line), the size in blocks (two bytes),
        ; and the text, which ends with a 0
.next_line
        jsr KERNAL_CHRIN        ; ROM: the link
        sta .link_low
        jsr KERNAL_CHRIN        ; ROM: (its second byte)
        ora .link_low
        beq .listing_done       ; a 0 link: no more lines
        lda IO_STATUS
        bne .listing_done       ; the listing ended early, or failed
        jsr KERNAL_CHRIN        ; ROM: the size in blocks
        sta entry_blocks
        jsr KERNAL_CHRIN        ; ROM: (its second byte)
        sta entry_blocks+1
        lda #0
        sta dir_line_len
        ; keep the line's text (as much as fits), up to the 0 that ends it
.next_char
        jsr KERNAL_CHRIN        ; ROM: a character of the line
        tay
        beq .end_of_line        ; the 0 at the end of the line
        ldx dir_line_len
        cpx #DIR_LINE_MAX
        bcs .check_status       ; no room: drop the character
        sta dir_line,x
        inc dir_line_len
.check_status
        lda IO_STATUS
        beq .next_char          ; more of the line to read
        bne .listing_done       ; (always taken) the listing ended or failed
.end_of_line
        lda .header_skipped
        bne .look_at_line       ; a file's line
        inc .header_skipped     ; the first line names the disk: pass it by
        bne .next_line          ; (always taken) on to the next line
.look_at_line
        jsr check_dir_entry     ; is it one of our files?
        lda IO_STATUS
        beq .next_line          ; more lines to read
.listing_done
        jsr KERNAL_CLRCHN       ; ROM: back to the keyboard
        lda #LF_DIR
        jsr KERNAL_CLOSE        ; ROM: close the directory
        clc                     ; report: read
        rts

; Look at one directory line in dir_line, of the form  "name"  type:
; take out the name, and if the type is SEQ or REL, see whether it is
; one of our files.
!zone check_dir_entry
check_dir_entry
        ldx #0
        ; find the quote that opens the name
.find_quote
        cpx dir_line_len
        beq .done               ; no name on this line
        lda dir_line,x
        inx
        cmp #PET_QUOTE
        bne .find_quote         ; not yet
        lda #0
        sta entry_name_len
        ; copy the name up to the closing quote
.copy_name
        cpx dir_line_len
        beq .done               ; the line ended inside the name
        lda dir_line,x
        inx
        cmp #PET_QUOTE
        beq .find_type          ; the end of the name
        ldy entry_name_len
        cpy #FILE_NAME_MAX
        bcs .copy_name          ; longer than a name can be: skip the rest
        sta entry_name,y
        inc entry_name_len
        bne .copy_name          ; (always taken) next character
        ; pass blanks, and a "*" (a file that was never closed), to reach the type
.find_type
        cpx dir_line_len
        beq .done               ; no type on this line
        lda dir_line,x
        cmp #PET_SPACE
        beq .pass               ; a blank: pass it
        cmp #PET_STAR
        bne .type_found         ; neither: the type starts here
.pass   inx
        bne .find_type          ; look at the next character
.type_found
        lda dir_line,x
        cmp #PET_LETTER_S
        bne .rel                ; not S: perhaps REL
        lda dir_line+1,x
        cmp #PET_LETTER_E
        bne .done               ; not SEQ
        lda dir_line+2,x
        cmp #PET_LETTER_Q
        bne .done               ; not SEQ
        jmp note_seq_file       ; a SEQ file: is it ours? (returns from there)
.rel    cmp #PET_LETTER_R
        bne .done               ; neither SEQ nor REL: not of interest
        lda dir_line+1,x
        cmp #PET_LETTER_E
        bne .done               ; not REL
        lda dir_line+2,x
        cmp #PET_LETTER_L
        bne .done               ; not REL
        jmp note_rel_file       ; a REL file: is it one of our caches? (returns from there)
.done   rts

; entry_name is a SEQ file. Looking in the whole file's place: is it the
; whole file? Looking in the parts' place: is it the parts' name followed
; by 01 to 99? What is found goes into seq_exists.
!zone note_seq_file
note_seq_file
.tens   = scratch_word          ; the first digit times 10
.digits = 2                     ; a part number has two digits
        lda scanning_parts
        bne .parts              ; looking for parts
        lda entry_name_len
        cmp file_name_len
        bne .done               ; a different length: not our file
        ldy #0
        ; compare the names character by character
.compare_file
        lda entry_name,y
        cmp file_name,y
        bne .done               ; different: not our file
        iny
        cpy file_name_len
        bne .compare_file       ; more characters to compare
        lda #1                  ; it is our file
        sta seq_exists
        lda entry_blocks        ; and this is its size
        sta file_blocks
        lda entry_blocks+1
        sta file_blocks+1
        rts
.parts  ldy #0
        ; does it start with the parts' name? compare character by character
.compare_parts
        cpy parts_name_len
        beq .check_number       ; all of the parts' name matches
        cpy entry_name_len
        beq .done               ; the name is shorter: not a part
        lda entry_name,y
        cmp parts_name,y
        bne .done               ; different: not a part
        iny
        bne .compare_parts      ; next character
.check_number
        lda entry_name_len
        sec
        sbc #.digits
        cmp parts_name_len
        bne .done               ; not exactly two characters more: not a part
        lda entry_name,y        ; the first digit
        sec
        sbc #PET_ZERO
        cmp #DIGITS_IN_BASE
        bcs .done               ; not a digit
        sta .tens               ; times 10
        asl
        asl
        adc .tens
        asl
        sta .tens
        lda entry_name+1,y      ; the second digit
        sec
        sbc #PET_ZERO
        cmp #DIGITS_IN_BASE
        bcs .done               ; not a digit
        adc .tens
        beq .done               ; "00" is not a part
        tax
        lda #1                  ; part X exists
        sta seq_exists,x
.done   rts

; entry_name is a REL file: is it vi64's cache of the whole file (when
; looking in its place) or of one of the parts (in the parts' place)?
; What is found goes into cache_exists.
!zone note_rel_file
note_rel_file
        ldx scanning_parts      ; file 0, or the parts from 1 on
        ; make each candidate's cache name and compare it with the entry
.next_file
        stx rel_file_no
        jsr make_name           ; the candidate's name
        jsr make_cache_name     ; and its cache's name
        lda cache_name_len
        cmp entry_name_len
        bne .not_this_one       ; a different length
        ldy #0
        ; compare the names character by character
.compare
        lda cache_name,y
        cmp entry_name,y
        bne .not_this_one       ; different
        iny
        cpy cache_name_len
        bne .compare            ; more characters to compare
        ldx rel_file_no
        lda #1                  ; this file has a cache
        sta cache_exists,x
        rts
.not_this_one
        lda scanning_parts
        beq .done               ; the whole file was the only candidate
        ldx rel_file_no
        inx
        cpx #FILE_SLOTS
        bne .next_file          ; try the next part
.done   rts

;---------------------------------------------------------------- caches
; Look at the vi64 cache of file X (the directory showed one). Returns
; CACHE_IS_FOREIGN if it is not vi64's cache of that file, CACHE_IS_CLEAN
; if all its edits are in the file, or CACHE_HAS_EDITS (edits not written
; to the file, or vi64 did not close it cleanly).
!zone check_one_cache
check_one_cache
.bytes_read = scratch_b
.magic_len  = 4                 ; "vi64" starts the header
.first_byte = 1                 ; read the record from its first byte
        jsr select_file         ; the file's name and place
        jsr make_cache_name     ; its cache's name
        jsr dos_text_clear      ; open the cache by its place and name alone
        jsr dos_text_add_prefix ; (place,
        jsr dos_text_add_cache_name ; name): the drive uses the record length
        lda #LF_REL             ; it was made with, so any REL file opens and
        jsr open_file_quietly   ; its header tells whether it is a cache
        bcc .opened             ; it is open
        jmp .foreign            ; it cannot be opened: not a cache we know
.opened
        jsr dos_text_clear      ; go to record 1, the header:
        lda #DOS_POSITION       ; "P", channel, record (two bytes), byte
        jsr dos_text_add        ; "P",
        lda #DOS_CHANNEL_OFS+LF_REL
        jsr dos_text_add        ; the channel,
        lda #<CACHE_HEADER_REC
        jsr dos_text_add        ; the record number (low byte),
        lda #>CACHE_HEADER_REC
        jsr dos_text_add        ; (high byte),
        lda #.first_byte
        jsr dos_text_add        ; the byte within the record
        jsr send_command        ; send it
        ldx #CACHE_HEADER_KEEP-1
        lda #0
        ; clear our copy of the header (the drive leaves out 0 bytes at its end)
.clear  sta cache_header,x
        dex
        bpl .clear              ; until all of it is clear
        ldx #LF_REL
        jsr KERNAL_CHKIN        ; ROM: read from the cache
        bcs .close              ; not possible: just close it
        lda #0
        sta IO_STATUS
        sta .bytes_read
        ; read the record to its end, keeping its start
.read_byte
        jsr KERNAL_CHRIN        ; ROM: one byte of the header
        ldx .bytes_read
        cpx #CACHE_HEADER_KEEP
        bcs .check_end          ; past what we keep: drop it
        sta cache_header,x
        inc .bytes_read
.check_end
        lda IO_STATUS
        beq .read_byte          ; not the end of the record yet
        jsr KERNAL_CLRCHN       ; ROM: back to the keyboard
        jsr read_drive_status   ; read the drive's status, which clears any error
.close  jsr KERNAL_CLRCHN       ; ROM: back to the keyboard
        lda #LF_REL
        jsr KERNAL_CLOSE        ; ROM: close the cache
        ldx #.magic_len-1
        ; it must start with "vi64": compare byte by byte
.check_magic
        lda cache_header,x
        cmp vi64_magic,x
        bne .foreign            ; it does not: not a vi64 cache
        dex
        bpl .check_magic        ; more bytes to compare
        lda cache_header+CACHE_H_NAME_LEN ; it must be the cache of this very file
        cmp cur_name_len
        bne .foreign            ; the name has another length
        tax
        dex
        ; compare the name, last character first
.check_name
        lda cache_header+CACHE_H_NAME,x
        cmp cur_name,x
        bne .foreign            ; another name
        dex
        bpl .check_name         ; more characters to compare
        lda cache_header+CACHE_H_MODIFIED
        bne .has_edits          ; edits that are not in the file
        lda cache_header+CACHE_H_CLEAN
        beq .has_edits          ; vi64 did not close it cleanly: assume edits
        lda #CACHE_IS_CLEAN
        rts
.has_edits
        lda #CACHE_HAS_EDITS
        rts
.foreign
        lda #CACHE_IS_FOREIGN
        rts

; Check the caches of files first_file to last_file. Clean ones are
; marked in cache_to_delete. Returns with carry set if any of them holds
; edits that are not in its file (they are listed, with advice).
!zone check_caches
check_caches
.found_edits = scratch_d
        lda #0
        sta .found_edits
        ldx first_file
        ; look at each file in the range
.next_file
        stx file_no
        lda cache_exists,x
        beq .file_done          ; no cache to check
        jsr check_one_cache     ; what kind of cache is it?
        ldx file_no
        cmp #CACHE_IS_CLEAN
        bne .not_clean          ; not a clean cache
        sta cache_to_delete,x   ; clean: delete it when its file changes
.not_clean
        cmp #CACHE_HAS_EDITS
        bne .file_done          ; no unsaved edits
        lda .found_edits
        bne .list_file          ; the heading is printed already
        inc .found_edits
        ldx #<m_unsaved
        ldy #>m_unsaved
        jsr print               ; the heading
.list_file
        jsr space               ; indent the name
        jsr space               ; (two blanks)
        ldx file_no
        jsr make_name           ; the file's name
        jsr print_cur_name      ; listed
        jsr newline             ; one name to a line
.file_done
        ldx file_no
        cpx last_file
        beq .all_checked        ; that was the last one
        inx
        bne .next_file          ; on to the next file
.all_checked
        lda .found_edits
        beq .no_edits           ; nothing unsaved anywhere
        ldx #<m_unsaved_advice
        ldy #>m_unsaved_advice
        jsr print               ; what to do about it
        sec                     ; report: stop here
        rts
.no_edits
        clc                     ; report: go ahead
        rts

; Delete the clean caches marked in cache_to_delete, for files first_file
; to last_file. A = how many were deleted.
!zone delete_clean_caches
delete_clean_caches
.deleted = scratch_c
        lda #0
        sta .deleted
        ldx first_file
        ; look at each file in the range
.next_file
        stx file_no
        lda cache_to_delete,x
        beq .file_done          ; nothing to delete for this file
        jsr select_file         ; the file's name and place
        jsr make_cache_name     ; its cache's name
        sec
        jsr delete_file         ; delete the cache
        inc .deleted
.file_done
        ldx file_no
        cpx last_file
        beq .all_done           ; that was the last one
        inx
        bne .next_file          ; on to the next file
.all_done
        lda .deleted
        rts

;---------------------------------------------------------------- data
; Fill the data buffer from the file being read (LF_SRC). buffer_end is
; set to where the data ends, end_of_file to 1 once the file's last byte
; is in, and data_ptr to the start of the buffer. Returns with carry set
; on a read error. RUN/STOP is checked every 256 bytes.
!zone fill_buffer
fill_buffer
        lda #<DATA_BUF
        sta data_ptr
        lda #>DATA_BUF
        sta data_ptr+1
        ldx #LF_SRC
        jsr KERNAL_CHKIN        ; ROM: read from the file
        bcs .failed             ; not possible
        lda #0
        sta IO_STATUS
        ; read byte after byte until the buffer is full or the file ends
.read_byte
        jsr KERNAL_CHRIN        ; ROM: one byte of the file
        ldy #0
        sta (data_ptr),y
        inc data_ptr
        bne .check_status       ; still within the same 256 bytes
        inc data_ptr+1
        jsr check_stop_key      ; every 256 bytes: has RUN/STOP been pressed?
.check_status
        lda IO_STATUS
        bne .status_set         ; the end of the file, or an error
        lda data_ptr+1
        cmp #>DATA_BUF_END
        bne .read_byte          ; room for more
        beq .filled             ; (always taken) the buffer is full
.status_set
        and #IO_ERRORS
        bne .failed             ; a time-out, or no drive: a read error
        lda #1                  ; the end of the file: its last byte is in
        sta end_of_file
.filled jsr KERNAL_CLRCHN       ; ROM: back to the keyboard
        lda data_ptr            ; the data ends here
        sta buffer_end
        lda data_ptr+1
        sta buffer_end+1
        lda #<DATA_BUF          ; work starts at the beginning
        sta data_ptr
        lda #>DATA_BUF
        sta data_ptr+1
        clc                     ; report: read
        rts
.failed jsr KERNAL_CLRCHN       ; ROM: back to the keyboard
        sec                     ; report: a read error
        rts

; Write the data from data_ptr up to data_end to the file being written
; (LF_DST), counting its bytes and lines. RUN/STOP is checked every 256
; bytes.
!zone write_run
write_run
        ldx #LF_DST
        jsr KERNAL_CHKOUT       ; ROM: write to the output file
        bcs .done               ; not possible
        ; write byte after byte until data_end is reached
.next_byte
        lda data_ptr
        cmp data_end
        bne .write_byte         ; not there yet
        lda data_ptr+1
        cmp data_end+1
        beq .done               ; the whole run is written
.write_byte
        ldy #0
        lda (data_ptr),y
        sta last_byte
        jsr KERNAL_CHROUT       ; ROM: write the byte to the file
        lda last_byte
        cmp #PET_RETURN
        bne .count              ; not the end of a line
        jsr count_line          ; a line ends here
.count  jsr count_byte          ; one byte more written
        inc data_ptr
        bne .next_byte          ; still within the same 256 bytes
        inc data_ptr+1
        jsr check_stop_key      ; every 256 bytes: has RUN/STOP been pressed?
        jmp .next_byte          ; on to the next byte
.done   jmp KERNAL_CLRCHN       ; ROM: back to keyboard and screen (and return)

; Count one line more, in this part and in total.
!zone count_line
count_line
        inc part_lines
        bne .total              ; no carry into the next byte
        inc part_lines+1
        bne .total              ; no carry into the third byte
        inc part_lines+2
.total  inc total_lines
        bne .done               ; no carry into the next byte
        inc total_lines+1
        bne .done               ; no carry into the third byte
        inc total_lines+2
.done   rts

; Count one byte more written.
!zone count_byte
count_byte
        inc total_bytes
        bne .done               ; no carry into the next byte
        inc total_bytes+1
        bne .done               ; no carry into the third byte
        inc total_bytes+2
.done   rts

; Show the line count of the part just done: "name01   500 lines". A last
; line without a RETURN counts as a line too.
!zone show_part_lines
show_part_lines
.count_width = 6                ; the count is right-aligned in 6 places
        jsr print_cur_name      ; the part's name
        lda #COUNT_COLUMN       ; blanks up to the count's column
        sec
        sbc cur_name_len
        tax
        ; print the blanks one by one
.pad    jsr space               ; one blank
        dex
        bne .pad                ; more blanks to print
        lda last_byte
        cmp #PET_RETURN
        beq .show_count         ; the part ends with a RETURN
        jsr count_line          ; a last line without a RETURN counts too,
        lda #PET_RETURN         ; but only once
        sta last_byte
.show_count
        lda part_lines
        sta number
        lda part_lines+1
        sta number+1
        lda part_lines+2
        sta number+2
        lda #.count_width
        jsr print_number        ; the count
        ldx #<m_lines
        ldy #>m_lines
        jsr print               ; " lines"
        jmp newline             ; end the line (and return from there)

; Show the totals: "1234 lines, 56789 bytes".
show_totals
        ldx #<total_lines
        ldy #>total_lines
        jsr print_counter       ; the lines
        ldx #<m_lines_comma
        ldy #>m_lines_comma
        jsr print               ; " lines, "
        ldx #<total_bytes
        ldy #>total_bytes
        jsr print_counter       ; the bytes
        ldx #<m_bytes
        ldy #>m_bytes
        jmp print               ; " bytes" (and return from there)

; Ask for the whole file, with the prompt at X/Y. Returns with carry set
; to quit (an empty line, or the back-arrow). Otherwise file_name,
; file_name_len and file_place are set, and the drive's command channel
; (logical file 15) is open.
!zone ask_whole_file
ask_whole_file
        stx message_ptr
        sty message_ptr+1
        ; ask until a usable answer comes
.ask_again
        ldx message_ptr
        ldy message_ptr+1
        jsr print               ; the prompt
        ldx #INPUT_MAX
        jsr read_line           ; let the user type the answer
        bcs .quit               ; cancelled
        lda #FILE_NAME_MAX
        sta name_max
        jsr parse_file_spec     ; take the answer apart
        bcs .ask_again          ; a bad entry: ask again
        cmp #0
        beq .quit               ; an empty line: quit
        lda device
        cmp shown_device
        beq .same_drive         ; the drive did not change
        sta shown_device
        jsr show_drive          ; show the new drive
.same_drive
        ldy parts_name_len
        beq .ask_again          ; "#9" alone: ask for a name on that drive
        sty file_name_len
        dey
        ; copy the name to file_name, last character first
.copy_name
        lda parts_name,y
        sta file_name,y
        dey
        bpl .copy_name          ; more characters to copy
        lda #LF_CMD2            ; a parts drive from an earlier answer
        jsr KERNAL_CLOSE        ; ROM: is no longer needed
        lda #LF_CMD
        sta command_file
        jsr open_command_channel ; talk to the drive
        bcs .ask_again          ; no such drive: ask again
        ldx #0
        jsr save_place          ; this is the whole file's place
        clc                     ; report: a file was named
        rts
.quit   sec                     ; report: quit
        rts

; Ask where the parts are: RETURN for next to the file, or a drive and/or
; a place, with a name for the parts if it is not the file's ("#9", "3:",
; "#9 3:", "//dir/:", "#9 notes"). The back-arrow quits the program.
; Sets parts_name, parts_name_len and parts_place, and opens logical
; file 14 as the command channel if the parts are on another drive.
!zone ask_parts_place
ask_parts_place
        ; ask until a usable answer comes
.ask_again
        ldx #<m_parts_on
        ldy #>m_parts_on
        jsr print               ; the prompt
        ldx #INPUT_MAX_PARTS
        jsr read_line           ; let the user type the answer
        bcc .parse              ; typed
        jmp quit                ; cancelled: leave the program
.parse  lda file_place+PLACE_DEVICE ; the whole file's drive, unless "#n" is typed
        sta device
        lda #PARTS_NAME_MAX
        sta name_max
        lda #1                  ; a prefix without a name is fine here
        sta name_optional
        jsr parse_file_spec     ; take the answer apart
        ldy #0                  ; (without disturbing its result)
        sty name_optional
        bcs .ask_again          ; a bad entry: ask again
        cmp #0
        bne .use_prefix         ; something was typed
        sta parts_name_len      ; an empty line: everything as for the file
.use_prefix
        lda prefix_len
        ora device_given
        bne .use_name           ; a drive or a prefix was typed
        ldy #PREFIX_MAX         ; neither: the whole file's prefix applies
        ; copy its length and characters
.copy_prefix
        lda file_place+PLACE_PREFIX_LEN,y
        sta prefix_len,y
        dey
        bpl .copy_prefix        ; more bytes to copy
.use_name
        lda parts_name_len
        bne .channel            ; a name was typed
        lda file_name_len       ; no name: the parts take the file's name
        cmp #PARTS_NAME_MAX+1
        bcc .name_fits          ; short enough for two digits more
        ldx #<m_need_name
        ldy #>m_need_name
        jsr print               ; ask for a shorter name
        jmp .ask_again          ; and ask again
.name_fits
        sta parts_name_len
        tay
        dey
        ; copy the file's name, last character first
.copy_name
        lda file_name,y
        sta parts_name,y
        dey
        bpl .copy_name          ; more characters to copy
.channel
        lda device              ; which command channel?
        cmp file_place+PLACE_DEVICE
        bne .other_drive        ; another drive: it needs its own
        lda #LF_CMD2            ; the same drive: share logical file 15
        jsr KERNAL_CLOSE        ; ROM: a second channel from before is not needed
        lda #LF_CMD
        sta command_file
        bne .save               ; (always taken) keep the place
.other_drive
        lda #LF_CMD2
        sta command_file
        jsr open_command_channel ; talk to the other drive
        bcs .ask_again_far      ; no such drive: ask again
.save   ldx #1
        jsr save_place          ; this is the parts' place
        jsr check_not_own_part  ; would the file be one of its own parts?
        bcs .ask_again_far      ; it would: ask again
        clc                     ; report: done
        rts
.ask_again_far
        jmp .ask_again          ; ask again (too far away for a branch)

; Would the whole file be one of its own parts? That is the case when
; both are in the same place (same drive, same prefix) and the file's
; name is the parts' name followed by 01 to 99. Then a message is printed
; and the routine returns with carry set.
!zone check_not_own_part
check_not_own_part
.tens   = scratch_word          ; the first digit
.digits = 2                     ; a part number has two digits
        lda file_place+PLACE_DEVICE
        cmp parts_place+PLACE_DEVICE
        bne .not_own            ; different drives
        lda file_place+PLACE_PREFIX_LEN
        cmp parts_place+PLACE_PREFIX_LEN
        bne .not_own            ; different prefixes
        tay
        beq .compare_names      ; no prefixes at all
        dey
        ; compare the prefixes, last character first
.compare_prefix
        lda file_place+PLACE_PREFIX,y
        cmp parts_place+PLACE_PREFIX,y
        bne .not_own            ; different prefixes
        dey
        bpl .compare_prefix     ; more characters to compare
.compare_names
        lda file_name_len
        sec
        sbc #.digits
        cmp parts_name_len
        bne .not_own            ; not two characters longer than the parts' name
        ldy #0
        ; compare the start of the file's name with the parts' name
.compare_char
        cpy parts_name_len
        beq .check_number       ; all of the parts' name matches
        lda file_name,y
        cmp parts_name,y
        bne .not_own            ; different
        iny
        bne .compare_char       ; next character
.check_number
        lda file_name,y         ; the first digit
        sec
        sbc #PET_ZERO
        cmp #DIGITS_IN_BASE
        bcs .not_own            ; not a digit
        sta .tens
        lda file_name+1,y       ; the second digit
        sec
        sbc #PET_ZERO
        cmp #DIGITS_IN_BASE
        bcs .not_own            ; not a digit
        ora .tens
        beq .not_own            ; "00" is not a part
        ldx #<m_own_part
        ldy #>m_own_part
        jsr print               ; say why the answer cannot be used
        sec                     ; report: it would be one of its parts
        rts
.not_own
        clc                     ; report: fine
        rts

; Show which drive is in use: "drive 8".
show_drive
        ldx #<m_drive
        ldy #>m_drive
        jsr print               ; "drive "
        lda device
        jsr print_byte_value    ; its number
        jmp newline             ; end the line (and return from there)

;---------------------------------------------------------------- start / exit
; Get going: all variables 0, the stack position remembered for quit,
; lower case on a clear screen, and the drive the program was loaded from.
!zone start_up
start_up
        lda #<common_end        ; clear the variables, from their start
        sta string_ptr
        lda #>common_end
        sta string_ptr+1
        ldy #0
        ; clear one byte after another up to vars_end
.clear_byte
        tya
        sta (string_ptr),y
        inc string_ptr
        bne .check_end          ; still within the same 256 bytes
        inc string_ptr+1
.check_end
        lda string_ptr
        cmp #<vars_end
        bne .clear_byte         ; not at the end yet
        lda string_ptr+1
        cmp #>vars_end
        bne .clear_byte         ; not at the end yet
        tsx                     ; remember the stack as it was when BASIC
        inx                     ; called the program (above start_up's
        inx                     ; return address), for quit
        stx basic_stack
        lda #PET_LOWER_CASE
        jsr KERNAL_CHROUT       ; ROM: switch to lower/upper case
        lda #PET_CLEAR
        jsr KERNAL_CHROUT       ; ROM: clear the screen
        lda LAST_DEVICE         ; the drive of the last LOAD
        cmp #DRIVE_FIRST
        bcs .is_drive           ; a disk drive
        lda #DRIVE_FIRST        ; loaded from tape or so: use drive 8
.is_drive
        sta device
        sta shown_device
        rts

; Leave the program from wherever it is: clean up, close the files and
; return to BASIC.
quit    jsr cleanup             ; the program's own tidying (see its source)
        jsr close_all_files     ; close everything
        ldx basic_stack         ; drop whatever is on the stack
        txs
        rts                     ; back to BASIC

; Check the RUN/STOP key (every 256 bytes read or written). If it is
; down, say so and quit.
!zone check_stop_key
check_stop_key
        jsr KERNAL_STOP         ; ROM: is RUN/STOP down?
        bne .not_pressed        ; no: carry on
        jsr KERNAL_CLRCHN       ; ROM: back to keyboard and screen
        ldx #<m_stopped
        ldy #>m_stopped
        jsr print               ; "stopped."
        jmp quit                ; and leave
.not_pressed
        rts

; Report a read error with the drive's message, and quit.
!zone report_read_error
report_read_error
        ldx #<m_read_error
        ldy #>m_read_error
        jsr print               ; "read error: "
        jsr read_drive_status   ; what the drive says
        bcs .leave              ; it says nothing
        jsr print_drive_status  ; show it
.leave  jmp quit                ; and leave

; After closing a file that was written: did the drive accept all of it?
; Returns with carry set, after a message, if it did not (a full disk).
!zone check_write_ok
check_write_ok
        jsr read_drive_status   ; ask the drive
        bcs .no_answer          ; no answer
        cmp #DOS_FIRST_ERROR
        bcc .done               ; no error
        jsr print_drive_status  ; show the error
        sec                     ; report: failed
.done   rts
.no_answer
        ldx #<m_no_device
        ldy #>m_no_device
        jsr print               ; the drive is gone
        sec                     ; report: failed
        rts

;---------------------------------------------------------------- texts
s_seq_read  !pet ",s,r", 0
s_seq_write !pet ",s,w", 0
m_drive     !pet "drive ", 0
m_parts_on  !pet "parts on: ", 0
m_need_name !pet "parts need a shorter name: type one,", PET_RETURN
            !pet "like notes, #9 notes or 3:notes.", PET_RETURN, 0
m_own_part  !pet "the file would be one of its parts.", PET_RETURN, 0
m_no_device !pet "device not present", PET_RETURN, 0
m_bad_drive !pet "drive numbers are 8 to 30", PET_RETURN, 0
m_bad_name  !pet "names: 1-16 characters (parts: 1-14),", PET_RETURN
            !pet "no , * ? = ", PET_QUOTE, PET_RETURN, 0
m_unsaved   !pet "vi64 has unsaved edits in:", PET_RETURN, 0
m_unsaved_advice
            !pet "open each in vi64: :w keeps the edits,", PET_RETURN
            !pet ":e! drops them. then try again.", PET_RETURN, 0
m_lines     !pet " lines", 0
m_lines_comma
            !pet " lines, ", 0
m_bytes     !pet " bytes", PET_RETURN, 0
m_stopped   !pet PET_RETURN, "stopped.", PET_RETURN, 0
m_read_error
            !pet "read error: ", 0
vi64_magic  !pet "vi64"         ; how every vi64 cache header starts

common_end
;---------------------------------------------------------------- variables
; The variables follow the program (start_up clears them).
INPUT_SIZE    = 40
NAME_SIZE     = FILE_NAME_MAX
CUR_NAME_SIZE = FILE_NAME_MAX+1
DOS_TEXT_SIZE = 64
STATUS_SIZE   = STATUS_TEXT_MAX+1
DIR_LINE_SIZE = DIR_LINE_MAX+1

basic_stack   = common_end      ; the stack as BASIC left it (for quit)
device        = basic_stack+1   ; the current place: drive,
command_file  = device+1        ; the logical file of its command channel,
prefix_len    = command_file+1  ; and the prefix
prefix        = prefix_len+1    ; PREFIX_MAX
PLACE_SIZE    = 3+PREFIX_MAX    ; a place copies these four variables:
PLACE_DEVICE  = device-device   ; where each of them is within a place
PLACE_PREFIX_LEN = prefix_len-device
PLACE_PREFIX  = prefix-device
file_place    = prefix+PREFIX_MAX ; PLACE_SIZE: the whole file's place
parts_place   = file_place+PLACE_SIZE ; PLACE_SIZE: the parts' place
shown_device  = parts_place+PLACE_SIZE ; the drive last shown on the screen
input_max     = shown_device+1  ; the most characters read_line takes
input_len     = input_max+1
input_buf     = input_len+1     ; INPUT_SIZE: the typed line
file_name_len = input_buf+INPUT_SIZE
file_name     = file_name_len+1 ; NAME_SIZE: the whole file's name
parts_name_len= file_name+NAME_SIZE
parts_name    = parts_name_len+1 ; NAME_SIZE: the parts' name (also the name parse_file_spec found)
cur_name_len  = parts_name+NAME_SIZE
cur_name      = cur_name_len+1  ; CUR_NAME_SIZE: the name of the file at hand
cache_name_len= cur_name+CUR_NAME_SIZE
cache_name    = cache_name_len+1 ; CUR_NAME_SIZE: its vi64 cache's name
dos_text_len  = cache_name+CUR_NAME_SIZE
dos_text      = dos_text_len+1  ; DOS_TEXT_SIZE: a name or command for the drive
drive_status_len = dos_text+DOS_TEXT_SIZE
drive_status  = drive_status_len+1 ; STATUS_SIZE: the drive's last message
dir_line_len  = drive_status+STATUS_SIZE
dir_line      = dir_line_len+1  ; DIR_LINE_SIZE: a line of a directory listing
entry_name_len= dir_line+DIR_LINE_SIZE
entry_name    = entry_name_len+1 ; NAME_SIZE: the name in that line
entry_blocks  = entry_name+NAME_SIZE ; 2: its size in blocks
file_blocks   = entry_blocks+2  ; 2: the whole file's size in blocks
cache_header  = file_blocks+2   ; CACHE_HEADER_KEEP: the start of a cache's header
seq_exists    = cache_header+CACHE_HEADER_KEEP ; FILE_SLOTS: file X exists (0 = the whole file)
cache_exists  = seq_exists+FILE_SLOTS ; FILE_SLOTS: file X has a REL file named as its cache
cache_to_delete = cache_exists+FILE_SLOTS ; FILE_SLOTS: file X has a clean vi64 cache to delete
number_digits = cache_to_delete+FILE_SLOTS ; NUMBER_DIGITS: digits of a number to print
number        = number_digits+NUMBER_DIGITS ; 3: a number to print or read
scratch_word  = number+3        ; 2: shared work bytes, used through local names
scratch_a     = scratch_word+2
scratch_b     = scratch_a+1
scratch_c     = scratch_b+1
list_column   = scratch_c+1     ; where on the line list_old_parts is
print_width   = list_column+1   ; the width print_number pads to
scratch_d     = print_width+1
open_file_no  = scratch_d+1     ; the logical file being opened
open_secondary= open_file_no+1  ; and its secondary address
rel_file_no   = open_secondary+1 ; the file whose cache name is being compared
file_no       = rel_file_no+1   ; the file a loop over files is at
first_file    = file_no+1       ; the range of files to check or clean up
last_file     = first_file+1
end_of_file   = last_file+1     ; the file being read has no more data
last_byte     = end_of_file+1   ; the last byte written
buffer_end    = last_byte+1     ; 2: where the data in the buffer ends
message_ptr   = buffer_end+2    ; 2: a message to print again
part_lines    = message_ptr+2   ; 3: lines in this part
total_lines   = part_lines+3    ; 3: lines in all
total_bytes   = total_lines+3   ; 3: bytes in all
counted_lines = total_bytes+3   ; 3: lines counted before slicing
lines_in_99_parts = counted_lines+3 ; 3: 99 times lines_per_part
part_count    = lines_in_99_parts+3 ; parts made or found
current_part  = part_count+1    ; the part being joined
lines_per_part= current_part+1  ; 2: lines per part, as typed
lines_so_far  = lines_per_part+2 ; 2: lines in the part being written
output_open   = lines_so_far+2  ; a file is open for writing
work_started  = output_open+1   ; files are being changed (for the message on a stop)
name_max      = work_started+1  ; the longest name parse_file_spec accepts
name_optional = name_max+1      ; parse_file_spec accepts a prefix alone
device_given  = name_optional+1 ; parse_file_spec found "#drive"
scanning_parts= device_given+1  ; scan_directory looks for the parts (else the file)
vars_end      = scanning_parts+1
