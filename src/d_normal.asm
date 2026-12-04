;======================================================================
; main loop
;======================================================================
!zone mainloop
mainloop
        lda #M_NORMAL
        sta mode
        jsr fix_cursor
        jsr flush
        jsr refresh
        jsr text_cursor
        jsr getkey
        jsr normal_cmd
        jmp mainloop

; Back in command mode: write everything that is only in RAM to the
; REL file.  A '*' in the top left corner shows while it happens.
; After a drive error it is not retried until the next change.
!zone flush
flush   lda needsync
        beq .x
        lda syncfail
        bne .x
        lda reu_on              ; (REU: this only fills the write
        bne +                   ; cache, no disk access)
        lda #$aa                ; reversed '*'
        sta HDRLN
+       jsr sync
        bcc .x
        lda #1
        sta syncfail
.x      rts

; keep the cursor inside the buffer/line and on screen
!zone fix_cursor
fix_cursor
        lda curline
        cmp nlines
        lda curline+1
        sbc nlines+1
        bcc +
        sec
        lda nlines
        sbc #1
        sta curline
        lda nlines+1
        sbc #0
        sta curline+1
+       lda lbvalid
        beq .ld
        lda lbline
        cmp curline
        bne .ld
        lda lbline+1
        cmp curline+1
        beq .lok
.ld     lda curline
        sta n1
        lda curline+1
        sta n1+1
        jsr lb_load
.lok    lda LBUF+1
        ldx mode
        bne .hm
        cmp #0
        beq .hm
        sec
        sbc #1
.hm     cmp curcol
        bcs .cok
        sta curcol
.cok    lda curline             ; above the window?
        cmp topline
        lda curline+1
        sbc topline+1
        bcs .below
        sec
        lda topline
        sbc curline
        sta t3
        lda topline+1
        sbc curline+1
        bne .center
        lda t3
        cmp #13
        bcs .center
        lda curline
        sta topline
        lda curline+1
        sta topline+1
        jmp .vchg
.below  clc
        lda topline
        adc #TROWS-1
        sta t3
        lda topline+1
        adc #0
        sta t4
        lda t3
        cmp curline
        lda t4
        sbc curline+1
        bcs .hor
        sec
        lda curline
        sbc t3
        sta t5
        lda curline+1
        sbc t4
        bne .center
        lda t5
        cmp #13
        bcs .center
        sec
        lda curline
        sbc #TROWS-1
        sta topline
        lda curline+1
        sbc #0
        sta topline+1
        jmp .vchg
.center sec
        lda curline
        sbc #11
        sta topline
        lda curline+1
        sbc #0
        sta topline+1
        bcs +
        lda #0
        sta topline
        sta topline+1
+       sec                     ; but no empty rows below the end
        lda nlines
        sbc #TROWS
        sta t3
        lda nlines+1
        sbc #0
        sta t4
        bcc .vchg
        lda t3
        cmp topline
        lda t4
        sbc topline+1
        bcs .vchg
        lda t3
        sta topline
        lda t4
        sta topline+1
.vchg   lda #0
        sta rdfrom
.hor    lda curcol
        cmp leftcol
        bcc .hfix
        sec
        sbc leftcol
        cmp #40
        bcc .x
.hfix   lda curcol
        cmp #40
        bcc .h0
        sec
        sbc #20
        jmp .hset
.h0     lda #0
.hset   cmp leftcol
        beq .x
        sta leftcol
        lda #0
        sta rdfrom
.x      rts

;======================================================================
; normal mode command
;======================================================================
!zone normal_cmd
normal_cmd
        sta cmdkey
        lda #0
        sta msglen
        sta count
        sta count+1
        sta hascount
        sta didchange
        sta recording
        lda cmdkey
.dig    jsr is_cnt_digit
        bcc .cmd
        jsr add_digit
        jsr getkey
        jmp .dig
.cmd    sta cmdkey
        sta recbuf
        lda #1
        sta reclen
        sta recording
        jsr calc_cnt
        lda #0
        sta opmode
        lda cmdkey
        jsr is_motion
        bcs .other
        lda cmdkey
        jsr do_motion
        bcs .end
        jsr apply_motion
        jmp .end
.other  lda #<ntab
        sta ptr1
        lda #>ntab
        sta ptr1+1
        lda cmdkey
        jsr dispatch
.end    lda #0
        sta recording
        lda didchange
        beq .x
        ldx reclen              ; remember the command for '.'
        stx dotlen
        dex
.c      lda recbuf,x
        sta dotbuf,x
        dex
        bpl .c
        lda count
        sta dotcnt
        lda count+1
        sta dotcnt+1
        lda hascount
        sta dothas
.x      rts

; C=1 if A continues a count (1-9, or 0 after a digit)
!zone is_cnt_digit
is_cnt_digit
        cmp #$31
        bcc .z
        cmp #$3a
        bcs .no
        sec
        rts
.z      cmp #$30
        bne .no
        ldx hascount
        beq .no
        sec
        rts
.no     clc
        rts

; count = count*10 + digit A (max 9999)
!zone add_digit
add_digit
        and #$0f
        sta t3
        lda #1
        sta hascount
        lda count+1
        cmp #>1000
        bcc .ok
        bne .cap
        lda count
        cmp #<1000
        bcc .ok
.cap    lda #<9999
        sta count
        lda #>9999
        sta count+1
        rts
.ok     lda count
        sta t4
        lda count+1
        sta t5
        asl count
        rol count+1
        asl count
        rol count+1
        clc
        lda count
        adc t4
        sta count
        lda count+1
        adc t5
        sta count+1
        asl count
        rol count+1
        clc
        lda count
        adc t3
        sta count
        bcc +
        inc count+1
+       rts

; cnt1 = count or 1, cnt8 = min(cnt1,255)
!zone calc_cnt
calc_cnt
        lda count
        sta cnt1
        lda count+1
        sta cnt1+1
        ora cnt1
        bne +
        lda #1
        sta cnt1
+       lda cnt1+1
        beq +
        lda #255
        sta cnt8
        rts
+       lda cnt1
        sta cnt8
        rts

; A = key; table (ptr1): key, handler-1 word; 0 ends.
; jumps to the handler, or returns C=1 if the key is not in the table
!zone dispatch
dispatch
        sta t0
        ldy #0
.l      lda (ptr1),y
        beq .nf
        cmp t0
        beq .f
        iny
        iny
        iny
        bne .l
.nf     sec
        rts
.f      iny
        lda (ptr1),y
        sta t1
        iny
        lda (ptr1),y
        pha
        lda t1
        pha
        clc
        rts

; C=0 if A is a motion key
!zone is_motion
is_motion
        sta t0
        ldy #0
.l      lda mtab,y
        beq .no
        cmp t0
        beq .yes
        iny
        iny
        iny
        bne .l
.no     sec
        rts
.yes    clc
        rts

; run motion A from the cursor: mline/mcol/mtype, C=1 failed
!zone do_motion
do_motion
        pha
        lda curline
        sta mline
        lda curline+1
        sta mline+1
        lda curcol
        sta mcol
        lda #0
        sta mtype
        lda #<mtab
        sta ptr1
        lda #>mtab
        sta ptr1+1
        pla
        jmp dispatch

!zone apply_motion
apply_motion
        lda mline
        sta curline
        lda mline+1
        sta curline+1
        lda mcol
        sta curcol
        lda mtype
        and #MT_KEEPW
        bne .x
        lda mcol
        sta wantcol
        lda mtype
        and #MT_EOL
        beq .x
        lda #$ff
        sta wantcol
.x      rts

;======================================================================
; motions
;======================================================================
!zone mo_h
mo_h    lda curcol
        beq .f
        sec
        sbc cnt8
        bcs +
        lda #0
+       sta mcol
        clc
        rts
.f      sec
        rts

!zone mo_l
mo_l    lda LBUF+1
        beq .f
        ldx opmode
        bne +
        sec
        sbc #1
+       sta t3
        lda curcol
        cmp t3
        bcs .f
        clc
        adc cnt8
        bcs .c
        cmp t3
        bcc +
.c      lda t3
+       sta mcol
        clc
        rts
.f      sec
        rts

!zone mo_jk
mo_j    clc
        lda curline
        adc cnt1
        sta mline
        lda curline+1
        adc cnt1+1
        sta mline+1
        jsr clamp_mline
        jmp mo_jk_end
mo_k    sec
        lda curline
        sbc cnt1
        sta mline
        lda curline+1
        sbc cnt1+1
        sta mline+1
        bcs mo_jk_end
        lda #0
        sta mline
        sta mline+1
mo_jk_end
        lda mline
        cmp curline
        bne +
        lda mline+1
        cmp curline+1
        beq .f
+       lda wantcol
        sta mcol
        lda #MT_LINE|MT_KEEPW
        sta mtype
        clc
        rts
.f      sec
        rts

!zone clamp_mline
clamp_mline
        lda mline
        cmp nlines
        lda mline+1
        sbc nlines+1
        bcc +
        sec
        lda nlines
        sbc #1
        sta mline
        lda nlines+1
        sbc #0
        sta mline+1
+       rts

!zone mo_0
mo_0    lda #0
        sta mcol
        clc
        rts

!zone mo_hat
mo_hat  lda #<LBUF
        sta ptr1
        lda #>LBUF
        sta ptr1+1
        jsr fnb
        sta mcol
        clc
        rts

!zone mo_dollar
mo_dollar
        clc
        lda curline
        adc cnt1
        sta mline
        lda curline+1
        adc cnt1+1
        sta mline+1
        lda mline
        bne +
        dec mline+1
+       dec mline
        jsr clamp_mline
        lda mline
        sta n1
        lda mline+1
        sta n1+1
        jsr line_len
        beq +
        sec
        sbc #1
+       sta mcol
        lda #MT_INCL|MT_EOL
        sta mtype
        clc
        rts

; G, gg and friends: line mline, column first non-blank, linewise
!zone mo_G
mo_G    lda hascount
        beq .last
        sec
        lda count
        sbc #1
        sta mline
        lda count+1
        sbc #0
        sta mline+1
        jmp mo_lineabs
.last   sec
        lda nlines
        sbc #1
        sta mline
        lda nlines+1
        sbc #0
        sta mline+1
mo_lineabs
        jsr clamp_mline
mo_fnb_line
        lda mline
        sta n1
        lda mline+1
        sta n1+1
        jsr line_ptr
        jsr fnb
        sta mcol
        lda #MT_LINE
        sta mtype
        clc
        rts

!zone mo_g
mo_g    jsr getkey
        cmp #kg
        bne .f
        lda #0
        sta mline
        sta mline+1
        lda hascount
        beq mo_lineabs
        sec
        lda count
        sbc #1
        sta mline
        lda count+1
        sbc #0
        sta mline+1
        jmp mo_lineabs
.f      sec
        rts

; visible text rows -> A
!zone vis_rows
vis_rows
        sec
        lda nlines
        sbc topline
        sta t3
        lda nlines+1
        sbc topline+1
        bne .full
        lda t3
        cmp #TROWS
        bcc +
.full   lda #TROWS
+       rts

!zone mo_HML
mo_H    jsr vis_rows
        sta t4
        ldx cnt8
        dex
        txa
        cmp t4
        bcc mo_rowoff
        ldx t4
        dex
        txa
mo_rowoff                       ; mline = topline + A
        clc
        adc topline
        sta mline
        lda topline+1
        adc #0
        sta mline+1
        jmp mo_lineabs
mo_L    jsr vis_rows
        sta t4
        ldx cnt8
        dex
        txa
        cmp t4
        bcc +
        ldx t4
        dex
        txa
+       sta t5
        ldx t4
        dex
        txa
        sec
        sbc t5
        jmp mo_rowoff
mo_M    jsr vis_rows
        sec
        sbc #1
        lsr
        jmp mo_rowoff

!zone mo_plus
mo_plus clc
        lda curline
        adc cnt1
        sta mline
        lda curline+1
        adc cnt1+1
        sta mline+1
        jsr clamp_mline
        lda mline
        cmp curline
        beq +
        jmp mo_fnb_line
+       lda mline+1
        cmp curline+1
        beq +
        jmp mo_fnb_line
+       sec
        rts
mo_minus
        sec
        lda curline
        sbc cnt1
        sta mline
        lda curline+1
        sbc cnt1+1
        sta mline+1
        bcs +
        lda #0
        sta mline
        sta mline+1
+       lda mline
        cmp curline
        beq +
        jmp mo_fnb_line
+       lda mline+1
        cmp curline+1
        beq +
        jmp mo_fnb_line
+       sec
        rts

; f F t T ; ,
!zone mo_find
mo_f    lda #0
        beq mo_fk
mo_F    lda #1
        bne mo_fk
mo_t    lda #2
        bne mo_fk
mo_T    lda #3
mo_fk   sta ftype
        jsr getkey
        cmp #K_ESC
        beq .f
        cmp #K_CTLV
        bne +
        jsr get_literal
+       sta lastfch
        lda ftype
        sta lastft
        lda #1
        sta havef
        jmp find_char
mo_semi lda havef
        beq .f
        lda lastft
        sta ftype
        jmp find_char
mo_comma
        lda havef
        beq .f
        lda lastft
        eor #1
        sta ftype
        jmp find_char
.f      sec
        rts

!zone find_char
find_char
        lda cnt8
        sta t4
        ldx curcol
        lda ftype
        and #1
        bne .back
.fw     inx
        cpx LBUF+1
        bcs .f
        lda LBUF+2,x
        cmp lastfch
        bne .fw
        dec t4
        bne .fw
        lda ftype
        cmp #2
        bne +
        dex
+       stx mcol
        lda #MT_INCL
        sta mtype
        clc
        rts
.back   txa
        beq .f
        dex
        lda LBUF+2,x
        cmp lastfch
        bne .back
        dec t4
        bne .back
        lda ftype
        cmp #3
        bne +
        inx
+       stx mcol
        lda #0
        sta mtype
        clc
        rts
.f      sec
        rts

; n N
!zone mo_n
mo_n    lda srchdir
        jmp mo_search
mo_N    lda srchdir
        eor #1
mo_search
        sta sdir
        lda srchlen
        bne +
        ldx #<m_nopat
        ldy #>m_nopat
        jsr msg_set
        sec
        rts
+       lda cnt8
        sta scnt
        lda curline
        sta sline
        lda curline+1
        sta sline+1
        lda curcol
        sta scol
.r      jsr search_once
        bcs .x
        lda mline
        sta sline
        lda mline+1
        sta sline+1
        lda mcol
        sta scol
        dec scnt
        bne .r
        lda #0
        sta mtype
        clc
.x      rts

;----------------------------------------------------------------------
; word motions, using a position iterator (pline, pcol)
!zone pos
pos_init
        lda curline
        sta pline
        lda curline+1
        sta pline+1
        lda curcol
        sta pcol
pos_load
        lda pline
        sta n1
        lda pline+1
        sta n1+1
        jsr line_ptr
        lda ptr1
        sta ppt
        lda ptr1+1
        sta ppt+1
        ldy #1
        lda (ppt),y
        sta plen
        rts

; class of the char at pcol: 0 blank, 1 word, 2 other, 3 empty line
pos_class
        lda plen
        bne +
        lda #3
        rts
+       lda pcol
        clc
        adc #2
        tay
        lda (ppt),y
; class of char A (X, Y preserved)
char_class
        cmp #$20
        beq .b
        cmp #$a0
        beq .b
        pha
        lda bigword
        bne .bw
        pla
        cmp #$30
        bcc .p
        cmp #$3a
        bcc .w
        cmp #$41
        bcc .p
        cmp #$5b
        bcc .w
        cmp #$61
        bcc .p
        cmp #$7b
        bcc .w
        cmp #$c1
        bcc .p
        cmp #$db
        bcc .w
.p      lda #2
        rts
.bw     pla
.w      lda #1
        rts
.b      lda #0
        rts

; one position forward across lines; C=1 at end of buffer
pos_fwd lda #0
        sta crossed
        lda pcol
        clc
        adc #1
        cmp plen
        bcs .nl
        sta pcol
        clc
        rts
.nl     clc
        lda pline
        adc #1
        sta t5
        lda pline+1
        adc #0
        sta t6
        lda t5
        cmp nlines
        lda t6
        sbc nlines+1
        bcs .end
        lda t5
        sta pline
        lda t6
        sta pline+1
        lda #0
        sta pcol
        lda #1
        sta crossed
        jsr pos_load
        clc
        rts
.end    sec
        rts

; one position back across lines; C=1 at start of buffer
pos_back
        lda #0
        sta crossed
        lda pcol
        beq .pl
        dec pcol
        clc
        rts
.pl     lda pline
        ora pline+1
        beq .st
        lda pline
        bne +
        dec pline+1
+       dec pline
        jsr pos_load
        lda plen
        beq +
        sec
        sbc #1
+       sta pcol
        lda #1
        sta crossed
        clc
        rts
.st     sec
        rts

pos_to_m
        lda pline
        sta mline
        lda pline+1
        sta mline+1
        lda pcol
        sta mcol
        rts

!zone mo_w
mo_w    lda #0
        beq +
mo_W    lda #1
+       sta bigword
        jsr pos_init
        lda cnt8
        sta wcnt
.r      jsr w_once
        bcs .e
        dec wcnt
        bne .r
.e      jsr pos_to_m
        lda #0
        sta mtype
        clc
        rts

!zone w_once
w_once  jsr pos_class
        sta wcls
        cmp #3
        beq .fe
        cmp #0
        beq .sw
.iw     jsr pos_fwd
        bcs .end
        lda crossed
        bne .nl
        jsr pos_class
        cmp wcls
        beq .iw
.sw     jsr pos_class
        cmp #0
        bne .ok
        jsr pos_fwd
        bcs .end
        lda crossed
        beq .sw
.nl     jsr pos_class
        cmp #3
        beq .ok
        cmp #0
        beq .sw
.ok     clc
        rts
.fe     jsr pos_fwd
        bcs .end
        jmp .nl
.end    lda opmode              ; operator: extend to end of line
        beq +
        lda plen
        sta pcol
+       sec
        rts

!zone mo_e
mo_e    lda #0
        beq +
mo_E    lda #1
+       sta bigword
        jsr pos_init
        lda cnt8
        sta wcnt
.r      jsr e_once
        bcs .e
        dec wcnt
        bne .r
.e      jsr pos_to_m
        lda #MT_INCL
        sta mtype
        clc
        rts

!zone e_once
e_once  jsr pos_fwd
        bcs .end
.sk     jsr pos_class
        cmp #0
        beq .adv
        cmp #3
        bne .w
.adv    jsr pos_fwd
        bcs .end
        jmp .sk
.w      sta wcls
.l      lda pcol
        clc
        adc #1
        cmp plen
        bcs .d
        clc
        adc #2
        tay
        lda (ppt),y
        jsr char_class
        cmp wcls
        bne .d
        inc pcol
        jmp .l
.d      clc
        rts
.end    sec
        rts

!zone mo_b
mo_b    lda #0
        beq +
mo_B    lda #1
+       sta bigword
        jsr pos_init
        lda cnt8
        sta wcnt
.r      jsr b_once
        bcs .e
        dec wcnt
        bne .r
.e      jsr pos_to_m
        lda #0
        sta mtype
        clc
        rts

!zone b_once
b_once  jsr pos_back
        bcs .end
.sk     jsr pos_class
        cmp #3
        beq .d
        cmp #0
        bne .w
        jsr pos_back
        bcs .end
        jmp .sk
.w      sta wcls
.l      lda pcol
        beq .d
        tay
        iny
        lda (ppt),y
        jsr char_class
        cmp wcls
        bne .d
        dec pcol
        jmp .l
.d      clc
        rts
.end    sec
        rts

;======================================================================
; operators d c y
;======================================================================
!zone cmd_op
cmd_op  lda cmdkey
        sta opkey
        lda count
        sta opcnt
        lda count+1
        sta opcnt+1
        lda hascount
        sta ophas
        lda #0
        sta count
        sta count+1
        sta hascount
        jsr getkey
.dig    jsr is_cnt_digit
        bcc .k
        jsr add_digit
        jsr getkey
        jmp .dig
.k      sta mkey
        lda ophas
        beq .c2
        lda hascount
        beq .c1
        jsr mul_counts
        jmp .c2
.c1     lda opcnt
        sta count
        lda opcnt+1
        sta count+1
        lda #1
        sta hascount
.c2     jsr calc_cnt
        lda mkey
        cmp opkey
        beq .cur
        cmp #K_ESC
        beq .x
        lda opkey
        cmp #kc
        bne .gen
        lda mkey
        cmp #kw
        beq .cw
        cmp #kW
        bne .gen
.cw     jmp op_cw
.gen    lda mkey
        jsr is_motion
        bcs .x
        lda #1
        sta opmode
        lda mkey
        jsr do_motion
        lda #0
        sta opmode
        bcs .x
        lda mtype
        and #MT_LINE
        bne .lines
        jsr char_range
        bcs .x
        jmp op_chars
.lines  lda mline
        cmp curline
        lda mline+1
        sbc curline+1
        bcs .fwd
        lda mline
        sta l0
        lda mline+1
        sta l0+1
        lda curline
        sta l1
        lda curline+1
        sta l1+1
        jmp op_lines
.fwd    lda curline
        sta l0
        lda curline+1
        sta l0+1
        lda mline
        sta l1
        lda mline+1
        sta l1+1
        jmp op_lines
.cur    jsr cur_range
        jmp op_lines
.x      rts

; l0 = curline, l1 = curline+cnt1-1 (clamped)
!zone cur_range
cur_range
        lda curline
        sta l0
        lda curline+1
        sta l0+1
        clc
        lda curline
        adc cnt1
        sta mline
        lda curline+1
        adc cnt1+1
        sta mline+1
        lda mline
        bne +
        dec mline+1
+       dec mline
        jsr clamp_mline
        lda mline
        sta l1
        lda mline+1
        sta l1+1
        rts

; count = opcnt * count (max 9999)
!zone mul_counts
mul_counts
        lda count
        sta n3
        lda count+1
        sta n3+1
        lda #0
        sta count
        sta count+1
.l      lda opcnt
        ora opcnt+1
        beq .x
        clc
        lda count
        adc n3
        sta count
        lda count+1
        adc n3+1
        sta count+1
        lda #<9999
        cmp count
        lda #>9999
        sbc count+1
        bcc .cap
        lda opcnt
        bne +
        dec opcnt+1
+       dec opcnt
        jmp .l
.cap    lda #<9999
        sta count
        lda #>9999
        sta count+1
.x      rts

; characterwise range in the current line -> cs/ce; C=1 if empty
!zone char_range
char_range
        lda mline
        cmp curline
        bne .cross
        lda mline+1
        cmp curline+1
        bne .cross
        lda mcol
        cmp curcol
        bcs .fwd
        sta cs
        lda curcol
        sta ce
        jmp .incl
.fwd    lda curcol
        sta cs
        lda mcol
        sta ce
.incl   lda mtype
        and #MT_INCL
        beq .clamp
        inc ce
.clamp  lda ce
        cmp LBUF+1
        bcc +
        lda LBUF+1
        sta ce
+       lda cs
        cmp ce
        bcs .empty
        clc
        rts
.cross  lda curline             ; motion left the line: stop at its end
        cmp mline
        lda curline+1
        sbc mline+1
        bcs .before
        lda curcol
        sta cs
        lda LBUF+1
        sta ce
        jmp .clamp
.before lda #0
        sta cs
        lda curcol
        sta ce
        jmp .clamp
.empty  sec
        rts

; d/c/y on LBUF[cs..ce)
!zone op_chars
op_chars
        jsr yank_chars
        lda opkey
        cmp #ky
        bne +
        lda cs
        sta curcol
        sta wantcol
        rts
+       jsr begin_cur
        jsr del_chars
        lda cs
        sta curcol
        sta wantcol
        lda #1
        sta lbdirty
        sta rdcur
        lda opkey
        cmp #kc
        beq .ins
        jmp change_end
.ins    lda #1
        sta inscnt
        lda #0
        sta insprefix
        lda #M_INSERT
        jmp insert_mode

; remove LBUF[cs..ce)
!zone del_chars
del_chars
        ldx cs
        ldy ce
.l      cpy LBUF+1
        beq .d
        lda LBUF+2,y
        sta LBUF+2,x
        inx
        iny
        bne .l
.d      stx LBUF+1
        rts

; begin a one-line change at the cursor
!zone begin_cur
begin_cur
        lda curline
        sta n1
        lda curline+1
        sta n1+1
        lda #1
        sta n2
        lda #0
        sta n2+1
        jmp change_begin

; d/c/y on lines l0..l1
!zone op_lines
op_lines
        sec
        lda l1
        sbc l0
        sta lncnt
        lda l1+1
        sbc l0+1
        sta lncnt+1
        inc lncnt
        bne +
        inc lncnt+1
+       jsr yank_lines
        lda #0
        rol
        sta yfail               ; 1: register overflow (message set)
        lda opkey
        cmp #ky
        beq .yank
        cmp #kc
        beq .chg
        jsr del_lines
        lda l0
        sta mline
        lda l0+1
        sta mline+1
        jsr mo_lineabs
        jsr apply_motion
        lda #0
        sta rdfrom
        lda yfail
        bne .x
        ldx #<m_fewer
        ldy #>m_fewer
        jmp lines_msg
.yank   lda l0
        sta curline
        lda l0+1
        sta curline+1
        lda yfail
        bne .x
        ldx #<m_yanked
        ldy #>m_yanked
        jmp lines_msg
.chg    lda l0
        sta n1
        lda l0+1
        sta n1+1
        lda lncnt
        sta n2
        lda lncnt+1
        sta n2+1
        jsr change_begin
        lda l1                  ; flag of the last line of the range
        sta n1
        lda l1+1
        sta n1+1
        jsr line_ptr
        ldy #0
        lda (ptr1),y
        sta newflag
        lda #0
        sta lbvalid
        lda lncnt
        cmp #2
        lda lncnt+1
        sbc #0
        bcc .one
        clc
        lda l0
        adc #1
        sta n1
        lda l0+1
        adc #0
        sta n1+1
        sec
        lda lncnt
        sbc #1
        sta n2
        lda lncnt+1
        sbc #0
        sta n2+1
        jsr drop_range
        jsr idx_delete
.x      rts
.one    lda l0
        sta curline
        sta n1
        lda l0+1
        sta curline+1
        sta n1+1
        jsr lb_load
        lda newflag
        sta LBUF
        lda #0
        sta LBUF+1
        sta curcol
        sta rdfrom
        lda #1
        sta lbdirty
        sta inscnt
        lda #0
        sta insprefix
        lda #M_INSERT
        jmp insert_mode

; "N fewer lines" style message when 3 or more lines
!zone lines_msg
lines_msg
        lda lncnt+1
        bne +
        lda lncnt
        cmp #3
        bcs +
        rts
+       stx lmptr
        sty lmptr+1
        lda #0
        sta msglen
        lda lncnt
        sta n1
        lda lncnt+1
        sta n1+1
        jsr msg_num
        ldx lmptr
        ldy lmptr+1
        jmp msg_add

; delete lines [l0, l0+lncnt) as one change
!zone del_lines
del_lines
        lda l0
        sta n1
        lda l0+1
        sta n1+1
        lda lncnt
        sta n2
        lda lncnt+1
        sta n2+1
        jsr change_begin
        lda #0
        sta lbvalid
        jsr drop_range
        lda n2
        cmp nlines
        bne .part
        lda n2+1
        cmp nlines+1
        bne .part
        jsr idx_delete          ; everything: leave one empty line
        lda #0
        sta n1
        sta n1+1
        sta n2+1
        lda #1
        sta n2
        jsr idx_insert
        ldx #<m_nolines
        ldy #>m_nolines
        jsr msg_set
        jmp change_end
.part   jsr idx_delete
        jmp change_end

; free the records of lines [n1, n1+n2) unless undo keeps them
; (n1, n2 preserved)
!zone drop_range
drop_range
        lda n1
        sta dr_l
        lda n1+1
        sta dr_l+1
        lda n2
        sta dr_c
        lda n2+1
        sta dr_c+1
.l      lda dr_c
        ora dr_c+1
        beq .x
        lda dr_l
        sta n1
        lda dr_l+1
        sta n1+1
        jsr get_rec
        lda uvalid
        beq .free
        jsr rec_protected
        bcs .keep
.free   jsr rec_free
.keep   inc dr_l
        bne +
        inc dr_l+1
+       lda dr_c
        bne +
        dec dr_c+1
+       dec dr_c
        jmp .l
.x      sec
        lda dr_l
        sbc n2
        sta n1
        lda dr_l+1
        sbc n2+1
        sta n1+1
        rts

; cw / cW: change to the end of the word
!zone op_cw
op_cw   lda #0
        ldx mkey
        cpx #kW
        bne +
        lda #1
+       sta bigword
        lda LBUF+1
        beq .cl
        ldx curcol
        lda LBUF+2,x
        jsr char_class
        cmp #0
        beq .cl
        sta wcls
.e      inx
        cpx LBUF+1
        bcs .ee
        lda LBUF+2,x
        jsr char_class
        cmp wcls
        beq .e
.ee     dex
        stx pcol
        lda curline
        sta pline
        lda curline+1
        sta pline+1
        jsr pos_load
        lda cnt8
        sta wcnt
.r      dec wcnt
        beq .d
        jsr e_once
        bcs .d
        lda pline
        cmp curline
        bne .eol
        lda pline+1
        cmp curline+1
        bne .eol
        jmp .r
.eol    lda LBUF+1
        sta ce
        jmp .go
.d      ldx pcol
        inx
        stx ce
.go     lda curcol
        sta cs
        lda #kc
        sta opkey
        jmp op_chars
.cl     lda curcol
        sta cs
        clc
        adc cnt8
        bcs +
        cmp LBUF+1
        bcc ++
+       lda LBUF+1
++      sta ce
        lda #kc
        sta opkey
        jmp op_chars

;======================================================================
; simple editing commands
;======================================================================
!zone cmd_x
cmd_x   lda LBUF+1
        beq .x
        lda curcol
        sta cs
        clc
        adc cnt8
        bcs .c
        cmp LBUF+1
        bcc +
.c      lda LBUF+1
+       sta ce
        lda #kd
        sta opkey
        jmp op_chars
.x      rts

cmd_X   lda curcol
        beq .x
        sta ce
        sec
        sbc cnt8
        bcs +
        lda #0
+       sta cs
        lda #kd
        sta opkey
        jmp op_chars

cmd_D   lda curcol
        sta cs
        lda LBUF+1
        sta ce
        cmp cs
        beq .x
        bcc .x
        lda #kd
        sta opkey
        jmp op_chars

cmd_C   lda curcol
        sta cs
        lda LBUF+1
        sta ce
        lda #kc
        sta opkey
        jmp op_chars

cmd_s   lda #kc
        sta opkey
        lda LBUF+1
        bne +
        lda #0
        sta cs
        sta ce
        jmp op_chars
+       lda curcol
        sta cs
        clc
        adc cnt8
        bcs .c2
        cmp LBUF+1
        bcc +
.c2     lda LBUF+1
+       sta ce
        jmp op_chars

cmd_S   lda #kc
        sta opkey
        jsr cur_range
        jmp op_lines

cmd_Y   lda #ky
        sta opkey
        jsr cur_range
        jmp op_lines

!zone cmd_r
cmd_r   jsr getkey
        cmp #K_ESC
        beq .x
        cmp #K_RET
        beq .split
        cmp #K_CTLV
        bne +
        jsr get_literal
+       sta rch
        clc
        lda curcol
        adc cnt8
        bcs .x
        cmp LBUF+1
        beq +
        bcs .x
+       sta ce
        jsr begin_cur
        ldx curcol
.l      lda rch
        sta LBUF+2,x
        inx
        cpx ce
        bne .l
        dex
        stx curcol
        stx wantcol
        lda #1
        sta lbdirty
        sta rdcur
        jmp change_end
.split  lda LBUF+1
        beq .x
        jsr begin_cur
        lda curcol
        sta cs
        clc
        adc #1
        sta ce
        jsr del_chars
        lda #1
        sta lbdirty
        jsr ins_split
        jsr change_end
        lda #0
        sta curcol
        sta wantcol
.x      rts

!zone cmd_tilde
cmd_tilde
        lda LBUF+1
        beq .x
        jsr begin_cur
        lda cnt8
        sta t4
        ldx curcol
.l      lda LBUF+2,x
        jsr toggle_case
        sta LBUF+2,x
        inx
        cpx LBUF+1
        bcs .e
        dec t4
        bne .l
.e      cpx LBUF+1
        bcc +
        ldx LBUF+1
        dex
+       stx curcol
        stx wantcol
        lda #1
        sta lbdirty
        sta rdcur
        jmp change_end
.x      rts

toggle_case
        cmp #$41
        bcc .n
        cmp #$5b
        bcc .up
        cmp #$61
        bcc .n
        cmp #$7b
        bcc .l6
        cmp #$c1
        bcc .n
        cmp #$db
        bcs .n
        and #$7f
        rts
.up     ora #$80
        rts
.l6     sec
        sbc #$20
.n      rts

; J: join lines
!zone cmd_J
cmd_J   lda cnt8
        cmp #2
        bcs +
        lda #2
+       sta jn
        sec
        lda nlines
        sbc curline
        sta t3
        lda nlines+1
        sbc curline+1
        bne +
        lda t3
        cmp jn
        bcs +
        sta jn
+       lda jn
        cmp #2
        bcc .x
        lda curline
        sta n1
        lda curline+1
        sta n1+1
        lda jn
        sta n2
        lda #0
        sta n2+1
        jsr change_begin
        dec jn
.l      jsr join_next
        bcs .s
        dec jn
        bne .l
.s      jsr change_end
        lda curcol
        sta wantcol
        lda #0
        sta rdfrom
.x      rts

; append line curline+1 to LBUF (vi style: one space, leading blanks
; of the next line removed); C=1 if too long
!zone join_next
join_next
        clc
        lda curline
        adc #1
        sta n1
        lda curline+1
        adc #0
        sta n1+1
        jsr line_ptr_tmp
        clc
        lda ptr1
        adc #2
        sta ptr2
        lda ptr1+1
        adc #0
        sta ptr2+1
        ldy #1
        lda (ptr1),y
        sta t3                  ; length of next line
        ldy #0
.sk     cpy t3
        beq .skd
        lda (ptr2),y
        cmp #$20
        beq .b
        cmp #$a0
        bne .skd
.b      iny
        bne .sk
.skd    sty t4                  ; first non-blank
        lda #0
        sta t5                  ; add a space?
        ldx LBUF+1
        beq .ns
        lda LBUF+1,x
        cmp #$20
        beq .ns
        lda t4
        cmp t3
        beq .ns
        inc t5
.ns     sec
        lda t3
        sbc t4
        clc
        adc t5
        bcs .long
        adc LBUF+1
        bcs .long
        cmp #LINEMAX+1
        bcs .long
        lda LBUF+1
        sta curcol
        ldx LBUF+1
        lda t5
        beq +
        lda #$20
        sta LBUF+2,x
        inx
+       ldy t4
.ap     cpy t3
        beq .apd
        lda (ptr2),y
        sta LBUF+2,x
        inx
        iny
        bne .ap
.apd    stx LBUF+1
        ldy #0
        lda (ptr1),y
        sta LBUF
        lda #1
        sta lbdirty
        clc
        lda curline
        adc #1
        sta n1
        lda curline+1
        adc #0
        sta n1+1
        lda #1
        sta n2
        lda #0
        sta n2+1
        jsr drop_range
        jsr idx_delete
        clc
        rts
.long   ldx #<m_toolong
        ldy #>m_toolong
        jsr msg_set
        sec
        rts

;----------------------------------------------------------------------
; p P
!zone cmd_put
cmd_p   lda #0
        beq +
cmd_P   lda #1
+       sta pbefore
        lda ytype
        bne +
        ldx #<m_noreg
        ldy #>m_noreg
        jmp msg_set
+       cmp #2
        bne put_lines
        jmp put_chars

put_lines
        lda #0                  ; total = ycount * cnt1 (capped)
        sta ptot
        sta ptot+1
        lda cnt1
        sta t5
        lda cnt1+1
        sta t6
.m      lda t5
        ora t6
        beq .md
        clc
        lda ptot
        adc ycount
        sta ptot
        lda ptot+1
        adc ycount+1
        sta ptot+1
        bcs .full
        lda #<MAXLINES
        cmp ptot
        lda #>MAXLINES
        sbc ptot+1
        bcc .full
        lda t5
        bne +
        dec t6
+       dec t5
        jmp .m
.md     clc
        lda nlines
        adc ptot
        sta n3
        lda nlines+1
        adc ptot+1
        sta n3+1
        bcs .full
        lda #<MAXLINES
        cmp n3
        lda #>MAXLINES
        sbc n3+1
        bcs .room
.full   ldx #<m_toomany
        ldy #>m_toomany
        jmp msg_set
.room   lda #0
        sta newflag
        lda curline
        sta pat
        lda curline+1
        sta pat+1
        lda pbefore
        bne .bef
        inc pat
        bne +
        inc pat+1
+       lda LBUF
        and #F_NOCR
        beq .bef
        sta newflag             ; p after a no-CR line: it moves down
        jsr begin_cur
        lda LBUF
        and #$ff-F_NOCR
        sta LBUF
        lda #1
        sta lbdirty
        jsr lb_commit
        jmp .ins
.bef    lda pat
        sta n1
        lda pat+1
        sta n1+1
        lda #0
        sta n2
        sta n2+1
        jsr change_begin
.ins    lda #0                  ; LBUF line numbers shift
        sta lbvalid
        lda pat
        sta n1
        lda pat+1
        sta n1+1
        lda ptot
        sta n2
        lda ptot+1
        sta n2+1
        jsr idx_insert
        lda pat
        sta pl
        lda pat+1
        sta pl+1
        lda cnt1
        sta pcnt
        lda cnt1+1
        sta pcnt+1
.copy   lda #<YBUF
        sta yptr
        lda #>YBUF
        sta yptr+1
        lda ycount
        sta t5
        lda ycount+1
        sta t6
.ln     lda yptr                ; record -> TMP2
        sta ptr3
        lda yptr+1
        sta ptr3+1
        jsr ybank_in
        ldy #1
        lda (ptr3),y
        clc
        adc #2
        sta wlen
        tax
        ldy #0
.c      lda (ptr3),y
        sta TMP2,y
        iny
        dex
        bne .c
        jsr ybank_out
        clc
        lda yptr
        adc wlen
        sta yptr
        bcc +
        inc yptr+1
+       lda t5                  ; last line of this copy?
        cmp #1
        bne .w
        lda t6
        bne .w
        lda TMP2
        and #$ff-F_NOCR
        sta TMP2
        lda pcnt                ; last copy: gets newflag
        cmp #1
        bne .w
        lda pcnt+1
        bne .w
        lda TMP2
        ora newflag
        sta TMP2
.w      lda t5
        pha
        lda t6
        pha
        jsr rec_alloc
        bcs .rfull
        lda pl
        sta n1
        lda pl+1
        sta n1+1
        jsr set_rec
        lda #<TMP2
        sta ptr4
        lda #>TMP2
        sta ptr4+1
        jsr rec_write
        lda newhigh
        beq +
        jsr check_write
+       lda #<TMP2
        sta ptr4
        lda #>TMP2
        sta ptr4+1
        jsr cache_put
        pla
        sta t6
        pla
        sta t5
        inc pl
        bne +
        inc pl+1
+       lda t5
        bne +
        dec t6
+       dec t5
        lda t5
        ora t6
        beq +
        jmp .ln
+       lda pcnt
        bne +
        dec pcnt+1
+       dec pcnt
        lda pcnt
        ora pcnt+1
        beq .done
        jmp .copy
.rfull  pla
        pla
        ldx #<m_relfull
        ldy #>m_relfull
        jsr msg_set
.done   jsr change_end
        lda pat
        sta mline
        lda pat+1
        sta mline+1
        jsr mo_lineabs
        jsr apply_motion
        lda #0
        sta rdfrom
        lda ptot
        sta lncnt
        lda ptot+1
        sta lncnt+1
        ldx #<m_more
        ldy #>m_more
        jmp lines_msg

!zone put_chars
put_chars
        lda #0                  ; total chars = ycount * cnt8
        sta t5
        sta t6
        ldx cnt8
.m      clc
        lda t5
        adc ycount
        sta t5
        bcc +
        inc t6
+       dex
        bne .m
        lda t6
        bne .long
        clc
        lda t5
        adc LBUF+1
        bcs .long
        cmp #LINEMAX+1
        bcs .long
        lda curcol              ; insert position
        ldx pbefore
        bne +
        ldx LBUF+1
        beq +
        clc
        adc #1
+       sta ppos
        jsr begin_cur
        lda cnt8
        sta t7
.rep    ldx LBUF+1              ; open a gap of ycount at ppos
.sh     cpx ppos
        beq .gap
        dex
        lda LBUF+2,x
        sta t3
        txa
        clc
        adc ycount
        tay
        lda t3
        sta LBUF+2,y
        jmp .sh
.gap    ldy #0
        ldx ppos
        jsr ybank_in
.cp     cpy ycount
        beq .cd
        lda YBUF,y
        sta LBUF+2,x
        inx
        iny
        bne .cp
.cd     jsr ybank_out
        stx ppos
        clc
        lda LBUF+1
        adc ycount
        sta LBUF+1
        dec t7
        bne .rep
        ldx ppos
        beq +
        dex
+       stx curcol
        stx wantcol
        lda #1
        sta lbdirty
        sta rdcur
        jmp change_end
.long   ldx #<m_toolong
        ldy #>m_toolong
        jmp msg_set

;----------------------------------------------------------------------
; undo / redo / repeat
!zone cmd_undo
cmd_u   lda uvalid
        beq .old
        lda uundone
        bne .old
        jsr undo_swap
        bcs .full
        lda #1
        sta uundone
        lda ucl
        sta curline
        lda ucl+1
        sta curline+1
        lda ucc
        sta curcol
        sta wantcol
        jmp .fin
.old    ldx #<m_oldest
        ldy #>m_oldest
        jmp msg_set
cmd_redo
        lda uvalid
        beq .new
        lda uundone
        beq .new
        jsr undo_swap
        bcs .full
        lda #0
        sta uundone
        lda uline
        sta curline
        lda uline+1
        sta curline+1
        lda #0
        sta curcol
        sta wantcol
.fin    lda #0
        sta rdfrom
        rts
.new    ldx #<m_newest
        ldy #>m_newest
        jmp msg_set
.full   ldx #<m_toomany
        ldy #>m_toomany
        jmp msg_set

!zone cmd_dot
cmd_dot lda dotlen
        beq .x
        lda hascount
        bne .c
        lda dothas
        beq .nc
        lda dotcnt
        sta n1
        lda dotcnt+1
        sta n1+1
        jmp .num
.c      lda count
        sta n1
        lda count+1
        sta n1+1
.num    jsr num2str
        ldy #0
.nl     cpy numlen
        beq .nc
        lda numtxt,y
        jsr kq_add
        iny
        bne .nl
.nc     ldy #0
.l      cpy dotlen
        beq .x
        lda dotbuf,y
        jsr kq_add
        iny
        bne .l
.x      rts

;======================================================================
; insert mode
;======================================================================
!zone cmd_ins
cmd_i   jsr begin_cur
cmd_i2  lda cnt8
        sta inscnt
        lda #0
        sta insprefix
        lda #M_INSERT
        jmp insert_mode
cmd_a   lda LBUF+1
        beq cmd_i
        inc curcol
        jmp cmd_i
cmd_I   lda #<LBUF
        sta ptr1
        lda #>LBUF
        sta ptr1+1
        jsr fnb
        sta curcol
        jmp cmd_i
cmd_A   lda LBUF+1
        sta curcol
        jmp cmd_i
cmd_R   jsr begin_cur
        lda #1
        sta inscnt
        lda #0
        sta insprefix
        lda #M_REPLACE
        jmp insert_mode

; o and O: open a line below/above
!zone cmd_open
cmd_o   jsr room_check
        bcs .x
        lda LBUF
        and #F_NOCR
        beq .plain
        jsr begin_cur           ; current line gives its no-CR flag away
        lda LBUF
        and #$ff-F_NOCR
        sta LBUF
        lda #1
        sta lbdirty
        jsr lb_commit
        lda #F_NOCR
        sta newflag
        jmp .ins
.plain  clc
        lda curline
        adc #1
        sta n1
        lda curline+1
        adc #0
        sta n1+1
        lda #0
        sta n2
        sta n2+1
        sta newflag
        jsr change_begin
.ins    clc
        lda curline
        adc #1
        sta curline
        lda curline+1
        adc #0
        sta curline+1
        jmp open_at
.x      rts

cmd_O   jsr room_check
        bcs .x
        lda curline
        sta n1
        lda curline+1
        sta n1+1
        lda #0
        sta n2
        sta n2+1
        sta newflag
        jsr change_begin
; insert an empty line at curline and enter insert mode
open_at lda #0
        sta lbvalid
        lda curline
        sta n1
        sta lbline
        lda curline+1
        sta n1+1
        sta lbline+1
        lda #1
        sta n2
        lda #0
        sta n2+1
        jsr idx_insert
        lda newflag
        sta LBUF
        lda #0
        sta LBUF+1
        sta curcol
        sta rdfrom
        lda #1
        sta lbvalid
        sta lbdirty
        lda cnt8
        sta inscnt
        lda #K_RET
        sta insprefix
        lda #M_INSERT
        jmp insert_mode

; C=1 (message) if no line can be added
room_check
        lda nlines
        cmp #<MAXLINES
        lda nlines+1
        sbc #>MAXLINES
        bcc +
        ldx #<m_toomany
        ldy #>m_toomany
        jsr msg_set
        sec
+       rts

; the insert / replace mode loop (change already begun)
!zone insert_mode
insert_mode
        sta mode
        lda #0
        sta inslen
        lda #1
        sta insok
.loop   jsr fix_cursor
        jsr refresh
        jsr text_cursor
        jsr getkey
        cmp #K_ESC
        bne +
        jmp .esc
+       cmp #K_RET
        beq .ret
        cmp #K_DEL
        beq .bs
        cmp #K_CTLV
        beq .lit
        cmp #K_LEFT
        beq .left
        cmp #K_RIGHT
        beq .right
        cmp #K_UP
        beq .up
        cmp #K_DOWN
        beq .down
        jsr ins_rec
        jsr ins_char
        jmp .loop
.lit    jsr get_literal
        jsr ins_rec_lit
        jsr ins_char
        jmp .loop
.ret    jsr ins_rec
        jsr ins_split
        jmp .loop
.bs     jsr ins_rec
        jsr ins_bs
        jmp .loop
.left   lda curcol
        beq +
        dec curcol
+       lda #0
        sta insok
        jmp .loop
.right  lda curcol
        cmp LBUF+1
        bcs +
        inc curcol
+       lda #0
        sta insok
        jmp .loop
.up     lda curline
        ora curline+1
        beq .loop
        jsr change_end
        lda curline
        bne +
        dec curline+1
+       dec curline
        jmp .vm
.down   clc
        lda curline
        adc #1
        sta t3
        lda curline+1
        adc #0
        sta t4
        lda t3
        cmp nlines
        lda t4
        sbc nlines+1
        bcc +
        jmp .loop
+       jsr change_end
        lda t3
        sta curline
        lda t4
        sta curline+1
.vm     jsr begin_cur
        lda #0
        sta insok
        jmp .loop
.esc    lda inscnt              ; count: replay the typed text
        cmp #2
        bcc .fin
        lda insok
        beq .fin
        dec inscnt
.rp     lda insprefix
        beq +
        jsr kq_add
+       ldy #0
.rl     cpy inslen
        beq .rd
        lda instxt,y
        jsr kq_add
        iny
        bne .rl
.rd     dec inscnt
        bne .rp
        lda #K_ESC
        jsr kq_add
        lda #1
        sta inscnt
        lda #0
        sta insok
        jmp .loop
.fin    jsr change_end
        lda #M_NORMAL
        sta mode
        lda curcol
        beq +
        dec curcol
+       lda curcol
        sta wantcol
        rts

; remember typed keys for a count repeat
!zone ins_rec
ins_rec_lit
        cmp #K_ESC
        beq .sp
        cmp #K_RET
        beq .sp
        cmp #K_DEL
        beq .sp
        cmp #K_CTLV
        beq .sp
        cmp #K_LEFT
        beq .sp
        cmp #K_RIGHT
        beq .sp
        cmp #K_UP
        beq .sp
        cmp #K_DOWN
        beq .sp
        bne ins_rec
.sp     pha
        lda #K_CTLV
        jsr ins_rec
        pla
ins_rec pha
        lda insok
        beq .x
        ldx inslen
        cpx #INSMAX
        bcc +
        lda #0
        sta insok
        beq .x
+       pla
        pha
        sta instxt,x
        inc inslen
.x      pla
        rts

; type char A at the cursor
!zone ins_char
ins_char
        sta t3
        lda mode
        cmp #M_REPLACE
        bne .ins
        lda curcol
        cmp LBUF+1
        bcs .ins
        tax
        lda t3
        sta LBUF+2,x
        inc curcol
        jmp .d
.ins    lda LBUF+1
        cmp #LINEMAX
        bcs .full
        ldx LBUF+1
.sh     cpx curcol
        beq +
        lda LBUF+1,x
        sta LBUF+2,x
        dex
        jmp .sh
+       lda t3
        sta LBUF+2,x
        inc LBUF+1
        inc curcol
.d      lda #1
        sta lbdirty
        sta rdcur
        rts
.full   ldx #<m_toolong
        ldy #>m_toolong
        jmp msg_set

; backspace (joins with the previous line at column 0)
!zone ins_bs
ins_bs  lda curcol
        beq .join
        lda mode
        cmp #M_REPLACE
        bne +
        dec curcol
        rts
+       ldx curcol
.l      cpx LBUF+1
        beq +
        lda LBUF+2,x
        sta LBUF+1,x
        inx
        bne .l
+       dec LBUF+1
        dec curcol
        lda #1
        sta lbdirty
        sta rdcur
        rts
.join   lda mode
        cmp #M_REPLACE
        bne +
        jmp .x
+       lda curline
        ora curline+1
        bne +
        jmp .x
+       lda uvalid
        bne +
        jmp .x
+       lda curline
        cmp uline
        bne .ok
        lda curline+1
        cmp uline+1
        bne .ok
        jsr extend_up
        bcs .x
.ok     sec
        lda curline
        sbc #1
        sta n1
        lda curline+1
        sbc #0
        sta n1+1
        jsr line_len
        clc
        adc LBUF+1
        bcs .long
        cmp #LINEMAX+1
        bcs .long
        ldx #0                  ; save this line in TMP2
.c      lda LBUF,x
        sta TMP2,x
        inx
        cpx #RECLEN
        bne .c
        lda #0
        sta lbvalid
        lda curline
        sta n1
        lda curline+1
        sta n1+1
        lda #1
        sta n2
        lda #0
        sta n2+1
        jsr drop_range
        jsr idx_delete
        lda curline
        bne +
        dec curline+1
+       dec curline
        lda curline
        sta n1
        lda curline+1
        sta n1+1
        jsr lb_load
        lda LBUF+1
        sta curcol
        tax
        ldy #0
.ap     cpy TMP2+1
        beq .apd
        lda TMP2+2,y
        sta LBUF+2,x
        inx
        iny
        bne .ap
.apd    stx LBUF+1
        lda TMP2
        sta LBUF
        lda #1
        sta lbdirty
        lda #0
        sta rdfrom
.x      rts
.long   ldx #<m_toolong
        ldy #>m_toolong
        jmp msg_set

; grow the change one line upwards (for backspace over a line start)
!zone extend_up
extend_up
        lda uold
        cmp #<UNDOMAX
        lda uold+1
        sbc #>UNDOMAX
        bcs .f
        lda #<UNDOL
        sta mvsrc
        lda #>UNDOL
        sta mvsrc+1
        lda #<UNDOL+2
        sta mvdst
        lda #>UNDOL+2
        sta mvdst+1
        lda uold
        asl
        sta mvlen
        lda uold+1
        rol
        sta mvlen+1
        jsr move_bwd
        lda uline
        bne +
        dec uline+1
+       dec uline
        lda uline
        sta n1
        lda uline+1
        sta n1+1
        jsr get_rec
        lda rec
        sta UNDOL
        lda rec+1
        sta UNDOL+1
        inc uold
        bne +
        inc uold+1
+       clc
        rts
.f      sec
        rts

; RETURN: split the line at the cursor
!zone ins_split
ins_split
        jsr room_check
        bcs .x
        ldx curcol
        ldy #0
.c      cpx LBUF+1
        beq +
        lda LBUF+2,x
        sta TMP2+2,y
        inx
        iny
        bne .c
+       sty TMP2+1
        lda LBUF
        sta TMP2
        lda curcol
        sta LBUF+1
        lda #0
        sta LBUF
        lda #1
        sta lbdirty
        jsr lb_commit
        clc
        lda curline
        adc #1
        sta n1
        sta curline
        lda curline+1
        adc #0
        sta n1+1
        sta curline+1
        lda #1
        sta n2
        lda #0
        sta n2+1
        sta lbvalid
        jsr idx_insert
        lda curline
        sta lbline
        lda curline+1
        sta lbline+1
        ldx #0
.c2     lda TMP2,x
        sta LBUF,x
        inx
        cpx #RECLEN
        bne .c2
        lda #1
        sta lbvalid
        sta lbdirty
        lda #0
        sta curcol
        sta rdfrom
.x      rts

; bank the KERNAL ROM out / in around reads of YBUF (A clobbered)
!zone ybank
ybank_in
        sei
        lda #$35
        sta $01
        rts
ybank_out
        lda #$36
        sta $01
        cli
        rts
