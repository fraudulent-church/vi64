;======================================================================
; command line on the status row.  X/Y = prompt string.
; Returns C=1 if cancelled, else cmdbuf (zero terminated) / cmdlen.
;======================================================================
!zone cmdline_read
cmdline_read
        stx mptr
        sty mptr+1
        ldy #0
.p      lda (mptr),y
        beq +
        sta cprompt,y
        iny
        bne .p
+       sty cplen
        lda #0
        sta cmdlen
.draw   ldy #39
        lda #$20
.clr    sta STATLN,y
        dey
        bpl .clr
        ldy #0
.pp     cpy cplen
        beq .pd
        lda cprompt,y
        jsr pet2scr
        sta STATLN,y
        iny
        bne .pp
.pd     lda #39                 ; visible width
        sec
        sbc cplen
        sta t3
        lda cmdlen              ; first visible char
        sec
        sbc t3
        bcs +
        lda #0
+       sta t4
        tax
.tx     cpx cmdlen
        beq .td
        lda cmdbuf,x
        jsr pet2scr
        sta STATLN,y
        inx
        iny
        bne .tx
.td     tya
        clc
        adc #<STATLN
        sta cptr
        lda #>STATLN
        adc #0
        sta cptr+1
        jsr getkey
        cmp #K_RET
        beq .done
        cmp #K_ESC
        beq .cancel
        cmp #K_STOP
        beq .cancel
        cmp #K_DEL
        beq .bs
        cmp #K_CTLV
        beq .lit
        cmp #K_LEFT
        beq .draw
        cmp #K_RIGHT
        beq .draw
        cmp #K_UP
        beq .draw
        cmp #K_DOWN
        beq .draw
.add    ldx cmdlen
        cpx #CMDMAX
        bcc +
        jmp .draw
+       sta cmdbuf,x
        inc cmdlen
        jmp .draw
.lit    jsr get_literal
        jmp .add
.bs     lda cmdlen
        beq .cancel
        dec cmdlen
        jmp .draw
.done   ldx cmdlen
        lda #0
        sta cmdbuf,x
        clc
        rts
.cancel lda #0
        sta cmdlen
        sta cmdbuf
        sec
        rts

;======================================================================
; normal mode commands that use the command line
;======================================================================
!zone cmd_colon
cmd_colon
        lda #0
        sta recording
        jsr reu_routed          ; REU: everything to disk first
        bcc +
        jsr sync_all
        bcc +
        lda colonfail           ; drive error: show it; a second ':'
        bne +                   ; opens the command line anyway
        inc colonfail
        rts
+       lda #0
        sta colonfail
        ldx #<p_colon
        ldy #>p_colon
        jsr cmdline_read
        bcs +
        jsr ex_cmd
+       lda #0
        sta didchange
        rts

!zone cmd_search
cmd_slash
        lda #0
        beq +
cmd_quest
        lda #1
+       sta sdir
        lda #0
        sta recording
        ldx #<p_slash
        ldy #>p_slash
        lda sdir
        beq +
        ldx #<p_quest
        ldy #>p_quest
+       jsr cmdline_read
        bcs .x
        lda cmdlen
        beq .old
        cmp #41
        bcc +
        lda #40
+       sta srchlen
        tax
        dex
.c      lda cmdbuf,x
        sta srchbuf,x
        dex
        bpl .c
.old    lda sdir
        sta srchdir
        jsr mo_search
        bcs .x
        jsr apply_motion
.x      rts

; * and #: search the word under the cursor
!zone cmd_star
cmd_star
        lda #0
        beq +
cmd_hash
        lda #1
+       sta sdir
        lda #0
        sta bigword
        ldx curcol
        cpx LBUF+1
        bcs .x
        lda LBUF+2,x
        jsr char_class
        cmp #1
        bne .x
.b      txa                     ; back to the word start
        beq .s
        lda LBUF+1,x
        jsr char_class
        cmp #1
        bne .s
        dex
        jmp .b
.s      ldy #0
.c      cpx LBUF+1
        beq .e
        lda LBUF+2,x
        jsr char_class
        cmp #1
        bne .e
        lda LBUF+2,x
        sta srchbuf,y
        inx
        iny
        cpy #40
        bcc .c
.e      sty srchlen
        lda sdir
        sta srchdir
        jsr mo_search
        bcs .x
        jsr apply_motion
.x      rts

!zone cmd_Z
cmd_Z   jsr getkey
        cmp #kZ
        bne +
        jmp ex_x
+       cmp #kQ
        bne +
        jmp do_quit
+       rts

;----------------------------------------------------------------------
; scrolling
!zone scroll
cmd_ctlf
        clc
        lda topline
        adc #TROWS-2
        sta topline
        bcc +
        inc topline+1
+       jsr clamp_top
        lda topline
        sta curline
        lda topline+1
        sta curline+1
        jmp scr_done
cmd_ctlb
        sec
        lda topline
        sbc #TROWS-2
        sta topline
        lda topline+1
        sbc #0
        sta topline+1
        bcs +
        lda #0
        sta topline
        sta topline+1
+       clc
        lda topline
        adc #TROWS-1
        sta curline
        lda topline+1
        adc #0
        sta curline+1
        jmp scr_done
cmd_ctld
        clc
        lda topline
        adc #TROWS/2
        sta topline
        bcc +
        inc topline+1
+       jsr clamp_top
        clc
        lda curline
        adc #TROWS/2
        sta curline
        bcs +
        jmp scr_done
+       inc curline+1
        jmp scr_done
cmd_ctlu
        sec
        lda topline
        sbc #TROWS/2
        sta topline
        lda topline+1
        sbc #0
        sta topline+1
        bcs +
        lda #0
        sta topline
        sta topline+1
+       sec
        lda curline
        sbc #TROWS/2
        sta curline
        lda curline+1
        sbc #0
        sta curline+1
        bcs scr_done
        lda #0
        sta curline
        sta curline+1
        jmp scr_done
cmd_ctle
        clc
        lda topline
        adc #1
        sta topline
        bcc +
        inc topline+1
+       jsr clamp_top
        lda curline
        cmp topline
        lda curline+1
        sbc topline+1
        bcs scr_done
        lda topline
        sta curline
        lda topline+1
        sta curline+1
        jmp scr_done
cmd_ctly
        lda topline
        ora topline+1
        beq scr_done
        lda topline
        bne +
        dec topline+1
+       dec topline
        clc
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
        bcs scr_done
        lda t3
        sta curline
        lda t4
        sta curline+1
scr_done
        lda curline             ; clamp to the buffer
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
+       lda wantcol
        sta curcol
        lda #0
        sta rdfrom
        rts
; topline <= nlines-1
clamp_top
        lda topline
        cmp nlines
        lda topline+1
        sbc nlines+1
        bcc +
        sec
        lda nlines
        sbc #1
        sta topline
        lda nlines+1
        sbc #0
        sta topline+1
+       rts

!zone cmd_misc
cmd_ctlg
        jsr info_msg
        ldx #<m_line
        ldy #>m_line
        jsr msg_add
        clc
        lda curline
        adc #1
        sta n1
        lda curline+1
        adc #0
        sta n1+1
        jmp msg_num
cmd_ctll
        jsr scr_init
        lda #0
        sta rdfrom
        rts

;======================================================================
; ex commands
;======================================================================
!zone ex_cmd
ex_cmd  ldx #0
        jsr skip_sp
        lda cmdbuf,x
        bne +
        rts
+       cmp #$25                ; %s
        bne .np
        lda cmdbuf+1,x
        cmp #ks
        beq +
        jmp .bad
+       inx
        inx
        lda #1
        sta suball
        jmp ex_subst
.np     cmp #ks                 ; s/../../
        bne .ns
        lda cmdbuf+1,x
        jsr is_alpha
        bcs .ns
        inx
        lda #0
        sta suball
        jmp ex_subst
.ns     cmp #$24                ; $
        bne .na
        sec
        lda nlines
        sbc #1
        sta n1
        lda nlines+1
        sbc #0
        sta n1+1
        jmp ex_goto
.na     cmp #$40                ; @ disk command
        bne .nd
        inx
        jsr skip_sp
        stx argpos
        jmp ex_at
.nd     jsr is_digit
        bcc .word
        jsr parse_num
        lda n1
        ora n1+1
        bne +
        jmp ex_goto
+       lda n1
        bne +
        dec n1+1
+       dec n1
        jmp ex_goto
.word   ldy #0
.wl     lda cmdbuf,x
        jsr is_alpha
        bcc .we
        cpy #6
        bcs .bad
        sta exw,y
        iny
        inx
        bne .wl
.we     sty exwlen
        lda #0
        sta bang
        lda cmdbuf,x
        cmp #$21
        bne +
        inc bang
        inx
+       jsr skip_sp
        stx argpos
        lda #<extab
        sta ptr1
        lda #>extab
        sta ptr1+1
.tl     ldy #0
        lda (ptr1),y
        beq .bad
.cmp    lda (ptr1),y
        beq .end
        cpy exwlen
        bcs .next
        cmp exw,y
        bne .next
        iny
        bne .cmp
.end    cpy exwlen
        bne .next
        iny
        lda (ptr1),y
        sta t1
        iny
        lda (ptr1),y
        pha
        lda t1
        pha
        rts
.next   ldy #0                  ; skip to the next entry
.sk     lda (ptr1),y
        beq +
        iny
        bne .sk
+       iny
        iny
        iny
        tya
        clc
        adc ptr1
        sta ptr1
        bcc .tl
        inc ptr1+1
        bne .tl
.bad    ldx #<m_notcmd
        ldy #>m_notcmd
        jmp msg_set

; :N - go to line n1 (0 based)
!zone ex_goto
ex_goto lda n1
        sta mline
        lda n1+1
        sta mline+1
        jsr mo_lineabs
        jmp apply_motion

!zone ex_handlers
ex_w    ldx argpos
        lda cmdbuf,x
        bne .other
        jsr write_current
        bcs .x
        jmp df_poll             ; the save changed the free blocks
.other  jsr parse_spec
        bcs .x
        jsr nb_reset
        lda #$40
        jsr nb_chr
        ldy #0
.p      cpy wplen
        beq +
        lda wprefix,y
        jsr nb_chr
        iny
        bne .p
+       lda #$3a
        jsr nb_chr
        ldy #0
.n      cpy wnlen
        beq +
        lda wname,y
        jsr nb_chr
        iny
        bne .n
+       ldx #<s_seqw
        ldy #>s_seqw
        jsr nb_str
        jsr write_seq
        bcs .x
        lda #0
        sta msglen
        lda #$22
        jsr msg_chr
        ldy #0
.m      cpy wnlen
        beq +
        lda wname,y
        jsr msg_chr
        iny
        bne .m
+       lda #$22
        jsr msg_chr
        ldx #<m_written
        ldy #>m_written
        jsr msg_add
        jmp df_poll
.x      rts

ex_wq   jsr write_current
        bcs .x
        jmp do_quit

ex_x    lda modified
        beq +
        jsr write_current
        bcs .x
+       jmp do_quit

ex_q    lda bang
        bne +
        lda modified
        bne e37
+       jmp do_quit

e37     ldx #<m_e37
        ldy #>m_e37
        jmp msg_set

ex_e    ldx argpos
        lda cmdbuf,x
        bne .oth
        lda bang
        bne ex_revert
        jmp info_msg
.oth    lda bang
        bne +
        lda modified
        bne e37
+       jmp ex_edit

; :e! - throw the cache away and reload the SEQ file
ex_revert
        jsr reu_discard         ; waiting writes belong to the old cache
        lda #0
        sta uvalid
        jsr build_cache
        bcs .fail
        jmp session_ready
.fail   jmp startup_err

; :e name - switch files
ex_edit jsr parse_spec
        bcs .x
        jsr lb_commit
        jsr undo_commit
        jsr sync_all
        bcs .x
        jsr close_rel
        jsr save_spec
        jsr use_spec
        jsr open_session
        bcc .x
        ldx #39                 ; keep the error, re-open the old file
.s      lda msgbuf,x
        sta msgsave,x
        dex
        bpl .s
        lda msglen
        sta msgsavel
        jsr restore_spec
        jsr open_session
        bcc +
        jmp startup_err
+       ldx #39
.r      lda msgsave,x
        sta msgbuf,x
        dex
        bpl .r
        lda msgsavel
        sta msglen
        rts

; :@ / :@cmd - disk commands run with no file open: the cache is
; brought up to date and closed (the edits stay in it, as after :q), then
; cmd goes to the drive at the file prompt. Refused if the cache cannot
; be written.
!zone ex_at
ex_at   jsr lb_commit
        jsr undo_commit
        jsr sync_all
        bcs .x                  ; (drive error shown, file still open)
        jsr close_rel
        jsr disk_cmd
        jmp startup_err         ; file prompt, status kept
.x      rts

; send the disk command in cmdbuf from argpos (none: status only), then
; show the drive status. Called with no file of ours open.
!zone disk_cmd
disk_cmd
        jsr open_cmd
        bcs .x
        ldy argpos
        lda cmdbuf,y
        beq .st
        ldx #LF_CMD
        jsr CHKOUT
        bcs .st
.l      lda cmdbuf,y
        beq +
        jsr CHROUT
        iny
        bne .l
+       jsr CLRCHN
.st     lda #10                 ; while the drive does not answer (after
        sta t7                  ; a reset command) try again for 5 s
.r      jsr read_err
        bcc +
        lda JIFFY
        adc #30-1
.w      cmp JIFFY
        bne .w
        dec t7
        bne .r
+       jmp msg_err
.x      rts

; quit: commit undo, sync the cache, leave
do_quit lda havefile
        beq .out
        jsr lb_commit
        jsr undo_commit
        jsr sync_all
        bcc .out
        lda quitfail            ; second attempt leaves anyway
        bne .out
        inc quitfail
        ldx #<m_syncfail
        ldy #>m_syncfail
        jmp msg_add
.out    jmp exit_basic

;----------------------------------------------------------------------
; :s/pat/rep/[g] and :%s/pat/rep/[g]   (x at the delimiter)
!zone ex_subst
ex_subst
        lda cmdbuf,x
        bne +
        jmp .bad
+       jsr is_alpha
        bcc +
        jmp .bad
+       lda cmdbuf,x
        sta delim
        inx
        ldy #0
.p      lda cmdbuf,x
        beq .pd
        cmp delim
        beq .pd1
        cpy #40
        bcc +
        jmp .bad
+       sta subpat,y
        iny
        inx
        bne .p
.pd1    inx
.pd     sty subplen
        ldy #0
.r      lda cmdbuf,x
        beq .rd
        cmp delim
        beq .rd1
        cpy #40
        bcs .bad
        sta repbuf,y
        iny
        inx
        bne .r
.rd1    inx
.rd     sty replen
        lda #0
        sta gflag
        lda cmdbuf,x
        cmp #kg
        bne +
        inc gflag
+       lda subplen
        beq .usel
        sta srchlen
        tay
        dey
.cp     lda subpat,y
        sta srchbuf,y
        dey
        bpl .cp
.usel   lda srchlen
        bne +
        ldx #<m_nopat
        ldy #>m_nopat
        jmp msg_set
+       lda suball
        bne .all
        jsr begin_cur
        jsr apply_sub
        php
        jsr change_end
        plp
        bcs .x
        lda subcnt
        beq .nf
        lda #0
        sta rdfrom
        ldx #<LBUF
        stx ptr1
        ldx #>LBUF
        stx ptr1+1
        jsr fnb
        sta curcol
        sta wantcol
.x      rts
.nf     jmp not_found
.bad    ldx #<m_notcmd
        ldy #>m_notcmd
        jmp msg_set
.all    lda #0
        sta n1
        sta n1+1
        sta stot
        sta stot+1
        sta slines
        sta slines+1
        sta cl
        sta cl+1
        lda nlines
        sta n2
        lda nlines+1
        sta n2+1
        jsr change_begin
.al     lda cl
        cmp nlines
        lda cl+1
        sbc nlines+1
        bcs .done
        jsr STOP
        beq .intr
        lda cl
        sta n1
        lda cl+1
        sta n1+1
        jsr lb_load
        jsr apply_sub
        bcs .done
        lda subcnt
        beq .nx
        lda #1
        sta lbdirty
        clc
        lda stot
        adc subcnt
        sta stot
        bcc +
        inc stot+1
+       inc slines
        bne +
        inc slines+1
+       lda cl
        sta slast
        lda cl+1
        sta slast+1
.nx     inc cl
        bne .al
        inc cl+1
        jmp .al
.intr   ldx #<m_intr
        ldy #>m_intr
        jsr msg_set
.done   jsr change_end
        lda #0
        sta rdfrom
        lda slines
        ora slines+1
        bne +
        lda msglen
        bne .x2
        jmp not_found
+       lda slast
        sta curline
        lda slast+1
        sta curline+1
        lda msglen
        bne .x2
        lda stot
        sta n1
        lda stot+1
        sta n1+1
        jsr msg_num
        ldx #<m_subs
        ldy #>m_subs
        jsr msg_add
        lda slines
        sta n1
        lda slines+1
        sta n1+1
        jsr msg_num
        ldx #<m_lines
        ldy #>m_lines
        jsr msg_add
.x2     rts

; substitute in LBUF; subcnt = number of replacements; C=1 too long
!zone apply_sub
apply_sub
        lda #0
        sta subcnt
        ldx #0
        ldy #0
.l      cpx LBUF+1
        bcs .done
        lda gflag
        bne .try
        lda subcnt
        bne .copy
.try    txa
        clc
        adc srchlen
        bcs .copy
        cmp LBUF+1
        beq +
        bcs .copy
+       stx t3
        sty t4
        ldy #0
.m      lda LBUF+2,x
        cmp srchbuf,y
        bne .nom
        inx
        iny
        cpy srchlen
        bne .m
        stx t3
        ldy t4
        ldx #0
.rp     cpx replen
        beq .rpd
        cpy #LINEMAX
        bcs .ovf
        lda repbuf,x
        sta TMP2+2,y
        iny
        inx
        bne .rp
.rpd    ldx t3
        inc subcnt
        jmp .l
.nom    ldx t3
        ldy t4
.copy   cpy #LINEMAX
        bcs .ovf
        lda LBUF+2,x
        sta TMP2+2,y
        iny
        inx
        jmp .l
.done   lda subcnt
        beq .x
        lda #1
        sta lbdirty
        sty LBUF+1
        ldx #0
.c      cpx LBUF+1
        beq .x
        lda TMP2+2,x
        sta LBUF+2,x
        inx
        bne .c
.x      clc
        rts
.ovf    ldx #<m_toolong
        ldy #>m_toolong
        jsr msg_set
        sec
        rts

;======================================================================
; search
;======================================================================
; from sline/scol in direction sdir -> mline/mcol; C=1 not found
!zone search_once
search_once
        lda #0
        sta wrapped
        lda sline
        sta n1
        sta cl
        lda sline+1
        sta n1+1
        sta cl+1
        jsr line_ptr_tmp
        lda sdir
        beq +
        jmp .bwd
+       ldx scol
        inx
        stx sfrom
        jsr find_fwd
        bcc .here
.fl     inc cl
        bne +
        inc cl+1
+       lda cl
        cmp nlines
        lda cl+1
        sbc nlines+1
        bcc +
        lda #0
        sta cl
        sta cl+1
        lda #1
        sta wrapped
+       jsr STOP
        beq .intr
        lda cl
        sta n1
        lda cl+1
        sta n1+1
        jsr line_ptr_tmp
        lda #0
        sta sfrom
        jsr find_fwd
        bcc .found
        lda cl
        cmp sline
        bne .fl
        lda cl+1
        cmp sline+1
        bne .fl
        jmp not_found
.here   sta mcol
        lda sline
        sta mline
        lda sline+1
        sta mline+1
        clc
        rts
.found  sta mcol
        lda cl
        sta mline
        lda cl+1
        sta mline+1
        lda wrapped
        beq +
        ldx #<m_wrapb
        ldy #>m_wrapb
        lda sdir
        beq .wm
        ldx #<m_wrapt
        ldy #>m_wrapt
.wm     jsr msg_set
+       clc
        rts
.intr   ldx #<m_intr
        ldy #>m_intr
        jsr msg_set
        sec
        rts
.bwd    lda scol
        beq .bl
        sec
        sbc #1
        sta smax
        jsr find_bwd
        bcc .here
.bl     lda cl
        ora cl+1
        bne +
        lda nlines
        sta cl
        lda nlines+1
        sta cl+1
        lda #1
        sta wrapped
+       lda cl
        bne +
        dec cl+1
+       dec cl
        jsr STOP
        beq .intr
        lda cl
        sta n1
        lda cl+1
        sta n1+1
        jsr line_ptr_tmp
        lda #$ff
        sta smax
        jsr find_bwd
        bcc .found
        lda cl
        cmp sline
        bne .bl
        lda cl+1
        cmp sline+1
        bne .bl
        jmp not_found

!zone not_found
not_found
        ldx #<m_notfound
        ldy #>m_notfound
        jsr msg_set
        ldy #0
.c      cpy srchlen
        beq +
        lda srchbuf,y
        jsr msg_chr
        iny
        bne .c
+       sec
        rts

; first match in record (ptr1) at or after sfrom -> A, C=0
!zone find_fwd
find_fwd
        ldy #1
        lda (ptr1),y
        sec
        sbc srchlen
        bcc .no
        sta flast
        lda sfrom
        sta fpos
.l      lda fpos
        cmp flast
        beq +
        bcs .no
+       clc
        adc #2
        tay
        ldx #0
.m      lda (ptr1),y
        cmp srchbuf,x
        bne .nx
        iny
        inx
        cpx srchlen
        bne .m
        lda fpos
        clc
        rts
.nx     inc fpos
        jmp .l
.no     sec
        rts

; last match in record (ptr1) starting at or before smax -> A, C=0
!zone find_bwd
find_bwd
        ldy #1
        lda (ptr1),y
        sec
        sbc srchlen
        bcc .no
        cmp smax
        bcc +
        lda smax
+       sta fpos
.l      lda fpos
        clc
        adc #2
        tay
        ldx #0
.m      lda (ptr1),y
        cmp srchbuf,x
        bne .nx
        iny
        inx
        cpx srchlen
        bne .m
        lda fpos
        clc
        rts
.nx     lda fpos
        beq .no
        dec fpos
        jmp .l
.no     sec
        rts

;======================================================================
; small parsing helpers
;======================================================================
!zone helpers
skip_sp lda cmdbuf,x
        cmp #$20
        bne +
        inx
        bne skip_sp
+       rts

; C=1 if A is a letter
is_alpha
        cmp #$41
        bcc .no
        cmp #$5b
        bcc .yes
        cmp #$c1
        bcc .no
        cmp #$db
        bcc .yes
.no     clc
        rts
.yes    sec
        rts

; decimal number at cmdbuf,x -> n1 (max 65535)
parse_num
        lda #0
        sta n1
        sta n1+1
.l      lda cmdbuf,x
        jsr is_digit
        bcc .x
        and #$0f
        sta t3
        lda n1+1
        cmp #$19
        bcs .sk
        lda n1
        sta t4
        lda n1+1
        sta t5
        asl n1
        rol n1+1
        asl n1
        rol n1+1
        clc
        lda n1
        adc t4
        sta n1
        lda n1+1
        adc t5
        sta n1+1
        asl n1
        rol n1+1
        clc
        lda n1
        adc t3
        sta n1
        bcc .sk
        inc n1+1
.sk     inx
        bne .l
.x      rts

;======================================================================
; start-up: ask for a file
;======================================================================
!zone startup
startup_err                     ; after a fatal error: keep the message
        ldx savesp              ; (reached from inside commands)
        txs
        jsr reu_discard
        jsr close_all
        lda #0
        sta havefile
        jmp +
startup lda #0
        sta msglen
+       jsr cache_init
        lda #0
        sta havefile
        sta quitfail
        jsr scr_init
        lda #2                  ; the fixed text, column 2
        sta t1
        ldx #0
.bl     stx t2
        lda bantab,x
        sta t0
        ldy bantab+2,x
        lda bantab+1,x
        tax
        jsr print_at
        ldx t2
        inx
        inx
        inx
        cpx #6*3
        bne .bl
        lda dev
        sta n1
        lda #0
        sta n1+1
        jsr num2str
        ldy #0
.dn     cpy numlen
        beq +
        lda numtxt,y
        jsr pet2scr
        sta SCREEN+10*40+8,y
        iny
        bne .dn
+       ldy #0                  ; last message on row 22
.ms     cpy msglen
        beq +
        lda msgbuf,y
        jsr pet2scr
        sta SCREEN+22*40,y
        iny
        bne .ms
+       ldx #<s_noreu           ; then the REU line on row 12 (built in
        ldy #>s_noreu           ; msgbuf, which is free again)
        jsr msg_set
        lda reustale
        beq +
        ldx #<s_stale
        ldy #>s_stale
        jsr msg_set
+       lda reu_on
        beq +
        jsr reu_banner_j
+       ldy #0
.rb     cpy msglen
        beq +
        lda msgbuf,y
        jsr pet2scr
        sta SCREEN+12*40+2,y
        iny
        bne .rb
+       lda #0
        sta msglen
.ask    ldx #<p_file
        ldy #>p_file
        jsr cmdline_read
        bcs .quit
        lda cmdlen
        beq .quit
        ldx #0
        jsr skip_sp
        lda cmdbuf,x
        cmp #$40                ; @ disk command
        bne +
        inx
        jsr skip_sp
        stx argpos
        jsr disk_cmd
        jmp startup_err         ; (keeps the status)
+       cmp #$23                ; #dev
        bne .nod
        inx
        jsr parse_num
        lda n1+1
        bne .bdev
        lda n1
        cmp #8
        bcc .bdev
        cmp #31
        bcs .bdev
        sta dev
        stx argpos
        jsr close_all
        ldx argpos
.dsp    lda cmdbuf,x
        cmp #$20
        beq +
        cmp #$2c
        bne .nod2
+       inx
        bne .dsp
.nod2   lda cmdbuf,x
        bne .nod
        jmp startup
.nod    jsr parse_spec
        bcs .again
        jsr use_spec
        jsr open_session
        bcs .again
        jmp mainloop
.again  jmp startup_err
.bdev   ldx #<m_baddev
        ldy #>m_baddev
        jsr msg_set
        jmp startup_err
.quit   jmp exit_basic

;======================================================================
; tables
;======================================================================
; normal mode commands: key, handler-1
ntab    !byte ki
        !word cmd_i-1
        !byte ka
        !word cmd_a-1
        !byte kI
        !word cmd_I-1
        !byte kA
        !word cmd_A-1
        !byte ko
        !word cmd_o-1
        !byte kO
        !word cmd_O-1
        !byte kR
        !word cmd_R-1
        !byte kx
        !word cmd_x-1
        !byte kX
        !word cmd_X-1
        !byte kD
        !word cmd_D-1
        !byte kC
        !word cmd_C-1
        !byte ks
        !word cmd_s-1
        !byte kS
        !word cmd_S-1
        !byte kY
        !word cmd_Y-1
        !byte kd
        !word cmd_op-1
        !byte kc
        !word cmd_op-1
        !byte ky
        !word cmd_op-1
        !byte kr
        !word cmd_r-1
        !byte K_POUND
        !word cmd_tilde-1
        !byte kJ
        !word cmd_J-1
        !byte kp
        !word cmd_p-1
        !byte kP
        !word cmd_P-1
        !byte ku
        !word cmd_u-1
        !byte K_CTLR
        !word cmd_redo-1
        !byte $2e
        !word cmd_dot-1
        !byte $3a
        !word cmd_colon-1
        !byte $2f
        !word cmd_slash-1
        !byte $3f
        !word cmd_quest-1
        !byte $2a
        !word cmd_star-1
        !byte $23
        !word cmd_hash-1
        !byte kZ
        !word cmd_Z-1
        !byte K_CTLG
        !word cmd_ctlg-1
        !byte K_CTLL
        !word cmd_ctll-1
        !byte K_CTLF
        !word cmd_ctlf-1
        !byte K_CTLB
        !word cmd_ctlb-1
        !byte K_CTLD
        !word cmd_ctld-1
        !byte K_CTLU
        !word cmd_ctlu-1
        !byte K_CTLE
        !word cmd_ctle-1
        !byte K_CTLY
        !word cmd_ctly-1
        !byte 0

; motions: key, handler-1
mtab    !byte kh
        !word mo_h-1
        !byte K_LEFT
        !word mo_h-1
        !byte K_DEL
        !word mo_h-1
        !byte kl
        !word mo_l-1
        !byte K_RIGHT
        !word mo_l-1
        !byte $20
        !word mo_l-1
        !byte kj
        !word mo_j-1
        !byte K_DOWN
        !word mo_j-1
        !byte kk
        !word mo_k-1
        !byte K_UP
        !word mo_k-1
        !byte $30
        !word mo_0-1
        !byte K_HOME
        !word mo_0-1
        !byte K_UPARR
        !word mo_hat-1
        !byte $24
        !word mo_dollar-1
        !byte kw
        !word mo_w-1
        !byte kW
        !word mo_W-1
        !byte kb
        !word mo_b-1
        !byte kB
        !word mo_B-1
        !byte ke
        !word mo_e-1
        !byte kE
        !word mo_E-1
        !byte kG
        !word mo_G-1
        !byte kg
        !word mo_g-1
        !byte kH
        !word mo_H-1
        !byte kM
        !word mo_M-1
        !byte kL
        !word mo_L-1
        !byte $2b
        !word mo_plus-1
        !byte K_RET
        !word mo_plus-1
        !byte $2d
        !word mo_minus-1
        !byte kf
        !word mo_f-1
        !byte kF
        !word mo_F-1
        !byte kt
        !word mo_t-1
        !byte kT
        !word mo_T-1
        !byte $3b
        !word mo_semi-1
        !byte $2c
        !word mo_comma-1
        !byte kn
        !word mo_n-1
        !byte kN
        !word mo_N-1
        !byte 0

; ex commands: name, 0, handler-1; a 0 name ends the table
extab   !pet "w", 0
        !word ex_w-1
        !pet "write", 0
        !word ex_w-1
        !pet "wq", 0
        !word ex_wq-1
        !pet "x", 0
        !word ex_x-1
        !pet "xit", 0
        !word ex_x-1
        !pet "q", 0
        !word ex_q-1
        !pet "quit", 0
        !word ex_q-1
        !pet "e", 0
        !word ex_e-1
        !pet "edit", 0
        !word ex_e-1
        !byte 0

;======================================================================
; strings (PETSCII)
;======================================================================
magic   !pet "vi64"
s_rel   !pet ",l,", 0
s_seqr  !pet ",s,r", 0
s_seqw  !pet ",s,w", 0
p_colon !pet ":", 0
p_slash !pet "/", 0
p_quest !pet "?", 0
p_file  !pet "file: ", 0
bantab  !byte 2, <s_banner, >s_banner, 3, <s_banner2, >s_banner2
        !byte 6, <s_help1, >s_help1, 7, <s_help2, >s_help2
        !byte 8, <s_help3, >s_help3, 10, <s_drive, >s_drive
s_banner  !pet "vi64 v1 - vi for the c64", 0
s_banner2 !pet "seq files edited through a rel cache", 0
s_help1 !pet "enter a file name, e.g.  readme", 0
s_help2 !pet "or with a path:  3:readme  //dir/:x", 0
s_help3 !pet "#9 name  drive 9   @i  disk command", 0
s_drive !pet "drive", 0
emptyrec !byte 0, 0
m_insert  !pet "-- insert --", 0
m_replace !pet "-- replace --", 0
m_devnp   !pet "device not present", 0
m_ioerr   !pet "i/o error", 0
m_relfull !pet "rel file full", 0
m_ybig    !pet "yank too big for the register", 0
m_badname !pet "bad file name", 0
m_baddev  !pet "bad drive number", 0
m_opening !pet "opening...", 0
m_building !pet "building cache...", 0
m_reading !pet "reading ", 0
m_writing !pet "writing...", 0
m_foreign !pet " is not a vi64 cache", 0
m_clash   !pet " belongs to another file", 0
m_unclean !pet " [unclean cache]", 0
m_lines   !pet " lines", 0
m_modif   !pet " [modified]", 0
m_toobig  !pet "file too large", 0
m_written !pet " written", 0
m_toolong !pet "line too long", 0
m_toomany !pet "too many lines", 0
m_noreg   !pet "nothing in register", 0
m_oldest  !pet "already at oldest change", 0
m_newest  !pet "already at newest change", 0
m_fewer   !pet " fewer lines", 0
m_more    !pet " more lines", 0
m_yanked  !pet " lines yanked", 0
m_nolines !pet "--no lines in buffer--", 0
m_nopat   !pet "no previous pattern", 0
m_notfound !pet "pattern not found: ", 0
m_wrapb   !pet "search hit bottom, continuing at top", 0
m_wrapt   !pet "search hit top, continuing at bottom", 0
m_intr    !pet "interrupted", 0
m_notcmd  !pet "not an editor command", 0
m_e37     !pet "no write since last change (add !)", 0
m_syncfail !pet " - cache not saved, quit again", 0
m_subs    !pet " substitutions on ", 0
m_line    !pet " - line ", 0
s_ram     !pet "ram ", 0
s_free    !pet " free  ", 0
s_noreu   !pet "no reu", 0
s_stale   !pet "reu found: load vi64 again to use it", 0
magic_reu !pet "reu1"
zerob     !byte 0

;======================================================================
; variables (not part of the program file; cleared at start)
;======================================================================
progend
; buffers in otherwise unused low RAM: the cassette buffer ($033C-$03FB)
; and $02A7-$02FF (neither BASIC nor the KERNAL uses them for disk work)
zpsave    = $033c-2         ; zpsave+2 .. zpsave+$8f = $033c-$03c9
namebuf   = $03ca           ; 48 bytes, $03ca-$03f9
cprompt   = $02a7           ; 40 bytes
msgsave   = $02cf           ; 40 bytes
exw       = $02f7           ; 8 bytes, ends $02fe
cmdbuf    = $0200           ; CMDMAX+2 = 80 bytes, $0200-$024f (BASIC's
                            ; input buffer; BASIC is switched out)
bss_start = progend
savesp    = bss_start
save01    = savesp+1
saved018  = save01+1
saverpt   = saved018+1
savenmi   = saverpt+1
dev       = savenmi+2
files_open = dev+1
havefile  = files_open+1
ioerr     = havefile+1
quitfail  = ioerr+1
newfile   = quitfail+1
drow      = newfile+1
curunder  = drow+1
pushback  = curunder+1
litv      = pushback+1
litn      = litv+1
kqlen     = litn+1
kqpos     = kqlen+1
reclen    = kqpos+1
dotlen    = reclen+1
dotcnt    = dotlen+1
dothas    = dotcnt+2
errlen    = dothas+1
errcode   = errlen+1
namelen   = errcode+1
numlen    = namelen+1
fplen     = numlen+1
fnlen     = fplen+1
rnlen     = fnlen+1
wplen     = rnlen+1
wnlen     = wplen+1
oplen     = wnlen+1
onlen     = oplen+1
cmdlen    = onlen+1
cplen     = cmdlen+1
exwlen    = cplen+1
bang      = exwlen+1
argpos    = bang+1
srchlen   = argpos+1
srchdir   = srchlen+1
sdir      = srchdir+1
scnt      = sdir+1
sline     = scnt+1
scol      = sline+2
sfrom     = scol+1
smax      = sfrom+1
fpos      = smax+1
flast     = fpos+1
wrapped   = flast+1
ytype     = wrapped+1
yused     = ytype+1
ycount    = yused+2
yptr      = ycount+2
uptr      = yptr+2
ucnt      = uptr+2
wcnt      = ucnt+2
ftype     = wcnt+1
lastft    = ftype+1
lastfch   = lastft+1
havef     = lastfch+1
opcnt     = havef+1
ophas     = opcnt+2
mkey      = ophas+1
lncnt     = mkey+1
newflag   = lncnt+2
dr_l      = newflag+1
dr_c      = dr_l+2
rch       = dr_c+2
jn        = rch+1
pbefore   = jn+1
ptot      = pbefore+1
pat       = ptot+2
pl        = pat+2
pcnt      = pl+2
ppos      = pcnt+2
inscnt    = ppos+1
insprefix = inscnt+1
inslen    = insprefix+1
insok     = inslen+1
pendf     = insok+1
pendb     = pendf+1
pendeof   = pendb+1
ieof      = pendeof+1
ilen      = ieof+1
iflag     = ilen+1
wbytes    = iflag+1
delim     = wbytes+3
subplen   = delim+1
replen    = subplen+1
gflag     = replen+1
subcnt    = gflag+1
suball    = subcnt+1
stot      = suball+1
slines    = stot+2
slast     = slines+2
msgsavel  = slast+2
lmptr     = msgsavel+1
yfail     = lmptr+2
spage     = yfail+1
sbytes    = spage+1
spg       = sbytes+2
d127      = spg+1
dr_p      = d127+2
dr_q      = dr_p+1
fdirty    = dr_q+1
syncfail  = fdirty+2
pctl      = syncfail+1
pctval    = pctl+2
acc       = pctval+1
pgdirty   = acc+3
reu_on    = pgdirty+PGBYTES
halfb     = reu_on+1
rbmask    = halfb+1
wslots    = rbmask+1
wrem      = wslots+2
wq        = wrem+2
ringbank  = wq+2
epoch     = ringbank+1
rhead     = epoch+1
rtail     = rhead+2
rcount    = rtail+2
ridx      = rcount+2
hdrdirty  = ridx+2
drainfail = hdrdirty+1
dhwm      = drainfail+1
wbypass   = dhwm+2
lastkey   = wbypass+1
idleok    = lastkey+1
dmac      = idleok+1
dmar      = dmac+2
dmal      = dmar+3
dmafix    = dmal+2
dscr      = dmafix+1
tagbuf    = dscr+1
cbase     = tagbuf+2
cslots    = cbase+1
reustale  = cslots+1
colonfail = reustale+1
ctaglo    = colonfail+1
ctaghi    = ctaglo+MAXSL
corder    = ctaghi+MAXSL
rowlo     = corder+MAXSL
rowhi     = rowlo+25
fprefix   = rowhi+25
fname     = fprefix+20
relname   = fname+16
wprefix   = relname+16
wname     = wprefix+20
oprefix   = wname+16
oname     = oprefix+20
hdrbuf    = oname+16
srchbuf   = hdrbuf+H_END
subpat    = srchbuf+41
repbuf    = subpat+41
recbuf    = repbuf+41
dotbuf    = recbuf+RECMAX
instxt    = dotbuf+RECMAX
kqbuf     = instxt+INSMAX
bss_end   = kqbuf+KQMAX

; small variables in the unused end of the free record stack area
; (FREESTK+2*FREEMAX-$74ff). Not cleared at start: dfstate is set before
; the header is first drawn, the rest are scratch.
lobss     = FREESTK+2*FREEMAX
lused     = lobss           ; status line: width of the message
hdrl      = lused+1         ; header: text length, end, limit
hend      = hdrl+1
hlim      = hend+1
ivec      = hlim+1          ; idle_run: routine to call
dfstate   = ivec+2          ; free blocks: 0 none, 1 dfree, 2 failed
dfree     = dfstate+1
dftime    = dfree+2         ; jiffy clock at the last read
dflines   = dftime+3
dfch      = dflines+1
lobss_end = dfch+1

; buffers in the unused end of the line index area (IDXEND-$cfff): the
; index never goes past IDXEND. Not cleared at start; none needs it.
hibss     = IDXEND
dcmd      = hibss
errbuf    = dcmd+48
msgbuf    = errbuf+40
numtxt    = msgbuf+40
rulbuf    = numtxt+6
hdrr      = rulbuf+16       ; header text (left side: 5+7+16 characters)
hibss_end = hdrr+28
