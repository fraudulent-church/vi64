;======================================================================
; drive I/O
;======================================================================
; open logical file A (= secondary address) on dev, name in namebuf
!zone open_lf
open_lf sta t0
        tay
        ldx dev
        lda t0
        jsr SETLFS
        lda namelen
        ldx #<namebuf
        ldy #>namebuf
        jsr SETNAM
        jmp OPEN

; read the drive status into errbuf; A = errcode (Z set if 00)
; C=1 if the device is not present
!zone read_err
read_err
        ldx #LF_CMD
        jsr CHKIN
        bcs .dnp
        lda #0
        sta STATUS
        ldy #0
.l      jsr CHRIN
        cmp #$0d
        beq .end
        cpy #38
        bcs +
        sta errbuf,y
        iny
+       lda STATUS
        beq .l
.end    sty errlen
        jsr CLRCHN
        lda STATUS
        bmi .dnp2
        lda errlen
        cmp #2
        bcc .dnp2
        lda errbuf
        sec
        sbc #$30
        asl
        sta t0
        asl
        asl
        clc
        adc t0
        clc
        adc errbuf+1
        sec
        sbc #$30
        sta errcode
        clc
        rts
.dnp    jsr CLRCHN
.dnp2   ldy #0
.c      lda m_devnp,y
        beq +
        sta errbuf,y
        iny
        bne .c
+       sty errlen
        lda #99
        sta errcode
        sec
        rts

; send dcmd (X bytes) on the command channel
!zone send_cmd
send_cmd
        stx t1
        ldx #LF_CMD
        jsr CHKOUT
        bcs .e
        ldy #0
.l      cpy t1
        beq .d
        lda dcmd,y
        jsr CHROUT
        iny
        bne .l
.d      jsr CLRCHN
        clc
        rts
.e      jsr CLRCHN
        sec
        rts

; position the REL channel to record 'rec', byte 1
!zone rel_pos
rel_pos lda #kp
        sta dcmd
        lda #$60+LF_REL
        sta dcmd+1
        lda rec
        sta dcmd+2
        lda rec+1
        sta dcmd+3
        lda #1
        sta dcmd+4
        ldx #5
        jmp send_cmd

; read record 'rec' into (ptr4), always 254 bytes (zero filled)
!zone rel_read
rel_read
        jsr rel_pos
        ldx #LF_REL
        jsr CHKIN
        lda #0
        sta STATUS
        ldy #0
.l      jsr CHRIN
        sta (ptr4),y
        iny
        cpy #RECLEN
        beq .d
        lda STATUS
        beq .l
        lda #0
.z      sta (ptr4),y
        iny
        cpy #RECLEN
        bne .z
.d      jmp CLRCHN

; write wlen bytes from (ptr4) to record 'rec'
!zone rel_write
rel_write
        jsr rel_pos
        ldx #LF_REL
        jsr CHKOUT
        ldy #0
.l      lda (ptr4),y
        jsr CHROUT
        iny
        cpy wlen
        bne .l
        jmp CLRCHN

; after writing a record beyond the old end of the file: check the
; drive status, 00 and 50 (record not present, file extended) are fine
!zone check_write
check_write
        jsr reu_routed          ; went to the REU: checked when drained
        bcc +
        rts
+       jsr read_err
        bcs .bad
        cmp #0
        beq .ok
        cmp #50
        beq .ok
.bad    jsr msg_err
        lda #1
        sta ioerr
.ok     rts

;======================================================================
; record cache: NSLOTS records of 256 bytes, move-to-front LRU
;======================================================================
!zone cache
cache_init
        ldx cslots
        dex
.i      lda #0
        sta ctaglo,x
        sta ctaghi,x
        txa
        sta corder,x
        dex
        bpl .i
        rts

; rec -> C=0 X=slot, or C=1
cache_find
        ldx cslots
        dex
.f      lda ctaglo,x
        cmp rec
        bne +
        lda ctaghi,x
        cmp rec+1
        beq .found
+       dex
        bpl .f
        sec
        rts
.found  clc
        rts

; make slot X most recently used (X preserved)
cache_touch
        stx t2
        ldy #0
.s      lda corder,y
        cmp t2
        beq .m
        iny
        cpy cslots
        bne .s
        dey
.m      cpy #0
        beq .t
        lda corder-1,y
        sta corder,y
        dey
        jmp .m
.t      lda t2
        sta corder
        tax
        rts

; least recently used slot -> X, tagged with rec
cache_victim
        ldy cslots
        ldx corder-1,y
        lda rec
        sta ctaglo,x
        lda rec+1
        sta ctaghi,x
        rts

; rec -> ptr1 (record image), read from disk on a miss
cache_get
        jsr cache_find
        bcc .hit
        jsr cache_victim
        txa
        pha
        clc
        adc cbase
        sta ptr4+1
        lda #0
        sta ptr4
        jsr rec_read
        jsr fix_rec4
        pla
        tax
.hit    jsr cache_touch
        lda #0
        sta ptr1
        txa
        clc
        adc cbase
        sta ptr1+1
        rts

; store record image (ptr4) for rec in the cache
cache_put
        jsr cache_find
        bcc +
        jsr cache_victim
+       jsr cache_touch
        txa
        clc
        adc cbase
        sta ptr1+1
        lda #0
        sta ptr1
        ldy #0
.c      lda (ptr4),y
        sta (ptr1),y
        iny
        cpy #RECLEN
        bne .c
        rts

; sanitise a line record image at (ptr4)
!zone fix_rec4
fix_rec4
        ldy #0
        lda (ptr4),y
        cmp #$ff                ; never written
        bne +
        lda #0
        sta (ptr4),y
        iny
        sta (ptr4),y
        rts
+       ldy #1
        lda (ptr4),y
        cmp #LINEMAX+1
        bcc +
        lda #LINEMAX
        sta (ptr4),y
+       rts

;======================================================================
; line access
;======================================================================
; n1 = line -> ptr1 = record image (LBUF, cache slot or empty line)
!zone line_ptr
line_ptr
        jsr lp_common
        bcc .x
        jmp cache_get
.x      rts

; like line_ptr, but a cache miss is read into TMPBUF (cache untouched)
line_ptr_tmp
        jsr lp_common
        bcc .x
        jsr cache_find
        bcs .miss
        lda #0
        sta ptr1
        txa
        clc
        adc cbase
        sta ptr1+1
        rts
.miss   lda #<TMPBUF
        sta ptr4
        sta ptr1
        lda #>TMPBUF
        sta ptr4+1
        sta ptr1+1
        jsr rec_read
        jmp fix_rec4

; C=0: ptr1 set (LBUF or empty); C=1: rec set, needs the record
lp_common
        lda lbvalid
        beq .r
        lda n1
        cmp lbline
        bne .r
        lda n1+1
        cmp lbline+1
        bne .r
        lda #<LBUF
        sta ptr1
        lda #>LBUF
        sta ptr1+1
        clc
        rts
.r      jsr get_rec
        lda rec
        ora rec+1
        bne .need
        lda #<emptyrec
        sta ptr1
        lda #>emptyrec
        sta ptr1+1
        clc
        rts
.need   sec
        rts

; length of line n1 -> A
!zone line_len
line_len
        jsr line_ptr
        ldy #1
        lda (ptr1),y
        rts

; first non-blank column of record (ptr1) -> A
!zone fnb
fnb     ldy #1
        lda (ptr1),y
        sta t3
        beq .z
        ldy #2
.l      lda (ptr1),y
        cmp #$20
        beq .n
        cmp #$a0
        bne .f
.n      iny
        tya
        sec
        sbc #2
        cmp t3
        bcc .l
        lda t3                  ; all blank: last column
        sec
        sbc #1
        rts
.f      tya
        sec
        sbc #2
        rts
.z      lda #0
        rts

;======================================================================
; line index
;======================================================================
!zone index
; n1 -> ptr2 = IDX + 2*n1
idx_ptr lda n1
        asl
        sta ptr2
        lda n1+1
        rol
        sta ptr2+1
        clc
        lda ptr2
        adc #<IDX
        sta ptr2
        lda ptr2+1
        adc #>IDX
        sta ptr2+1
        rts

get_rec jsr idx_ptr
        ldy #0
        lda (ptr2),y
        sta rec
        iny
        lda (ptr2),y
        sta rec+1
        rts

set_rec jsr idx_ptr
        ldy #0
        lda rec
        sta (ptr2),y
        iny
        lda rec+1
        sta (ptr2),y
; the index record holding entry n1 must be rewritten
mark_n1 lda n1
        sta d127
        lda n1+1
        sta d127+1
        jsr div127
        jmp pg_set

; entries n1.. moved (insert/delete): every record from n1 on changes
dirty_n1
        lda n1
        cmp idxdirty
        lda n1+1
        sbc idxdirty+1
        bcs .x
        lda n1
        sta idxdirty
        lda n1+1
        sta idxdirty+1
.x      rts

; open n2 new entries (rec 0) at line n1; C=1 if too many lines
idx_insert
        clc
        lda nlines
        adc n2
        sta n3
        lda nlines+1
        adc n2+1
        sta n3+1
        bcs .full
        lda #<MAXLINES
        cmp n3
        lda #>MAXLINES
        sbc n3+1
        bcc .full
        sec
        lda nlines
        sbc n1
        sta mvlen
        lda nlines+1
        sbc n1+1
        sta mvlen+1
        asl mvlen
        rol mvlen+1
        jsr idx_ptr
        lda ptr2
        sta mvsrc
        lda ptr2+1
        sta mvsrc+1
        lda n2
        asl
        sta mvdst
        lda n2+1
        rol
        sta mvdst+1
        clc
        lda mvdst
        adc mvsrc
        sta mvdst
        lda mvdst+1
        adc mvsrc+1
        sta mvdst+1
        jsr move_bwd
        lda n3
        sta nlines
        lda n3+1
        sta nlines+1
        jsr dirty_n1
        jsr idx_ptr
        lda ptr2
        sta mvdst
        lda ptr2+1
        sta mvdst+1
        lda n2
        asl
        sta mvlen
        lda n2+1
        rol
        sta mvlen+1
        jsr mem_zero
        clc
        rts
.full   sec
        rts

; remove n2 entries at line n1
idx_delete
        sec
        lda nlines
        sbc n1
        sta mvlen
        lda nlines+1
        sbc n1+1
        sta mvlen+1
        sec
        lda mvlen
        sbc n2
        sta mvlen
        lda mvlen+1
        sbc n2+1
        sta mvlen+1
        asl mvlen
        rol mvlen+1
        jsr idx_ptr
        lda ptr2
        sta mvdst
        lda ptr2+1
        sta mvdst+1
        lda n2
        asl
        sta mvsrc
        lda n2+1
        rol
        sta mvsrc+1
        clc
        lda mvsrc
        adc mvdst
        sta mvsrc
        lda mvsrc+1
        adc mvdst+1
        sta mvsrc+1
        jsr move_fwd
        sec
        lda nlines
        sbc n2
        sta nlines
        lda nlines+1
        sbc n2+1
        sta nlines+1
        jmp dirty_n1

;======================================================================
; memory moves (mvsrc, mvdst, mvlen)
;======================================================================
; mark the index records holding entries [n1, n1+n2) (n1/n2 kept)
!zone dirty_range
dirty_range
        lda n2
        ora n2+1
        beq .x
        lda n1
        sta d127
        lda n1+1
        sta d127+1
        jsr div127
        sta dr_p
        clc
        lda n1
        adc n2
        sta d127
        lda n1+1
        adc n2+1
        sta d127+1
        lda d127
        bne +
        dec d127+1
+       dec d127
        jsr div127
        sta dr_q
.l      lda dr_p
        jsr pg_set
        lda dr_p
        cmp dr_q
        beq .x
        inc dr_p
        bne .l
.x      rts

; d127 / 127 -> A (index record of entry d127); d127 destroyed
!zone div127
div127  ldx #0
.l      sec
        lda d127
        sbc #127
        tay
        lda d127+1
        sbc #0
        bcc .d
        sta d127+1
        sty d127
        inx
        bne .l
.d      txa
        rts

; index record dirty bits: A = record number (0..)
!zone pgbits
pg_bit  pha
        lsr
        lsr
        lsr
        tax
        pla
        and #7
        tay
        lda bitmask,y
        rts
pg_set  jsr pg_bit
        ora pgdirty,x
        sta pgdirty,x
        rts
pg_test jsr pg_bit              ; Z=1 if clean
        and pgdirty,x
        rts
pg_clear
        lda #0
        ldx #PGBYTES-1
.c      sta pgdirty,x
        dex
        bpl .c
        lda #$ff                ; and nothing moved, free list clean
        sta idxdirty
        sta idxdirty+1
        sta fdirty
        sta fdirty+1
        rts
bitmask !byte 1, 2, 4, 8, 16, 32, 64, 128

!zone move
move_fwd
        ldy #0
        ldx mvlen+1
        beq .rem
.pg     lda (mvsrc),y
        sta (mvdst),y
        iny
        bne .pg
        inc mvsrc+1
        inc mvdst+1
        dex
        bne .pg
.rem    ldx mvlen
        beq .x
.r      lda (mvsrc),y
        sta (mvdst),y
        iny
        dex
        bne .r
.x      rts

!zone move_bwd
move_bwd
        clc
        lda mvsrc+1
        adc mvlen+1
        sta mvsrc+1
        clc
        lda mvdst+1
        adc mvlen+1
        sta mvdst+1
        ldy mvlen
        beq .pages
.r      dey
        lda (mvsrc),y
        sta (mvdst),y
        cpy #0
        bne .r
.pages  ldx mvlen+1
        beq .x
.pg     dec mvsrc+1
        dec mvdst+1
        ldy #$ff
.b      lda (mvsrc),y
        sta (mvdst),y
        dey
        cpy #$ff
        bne .b
        dex
        bne .pg
.x      rts

!zone mem_zero
mem_zero
        lda #0
        ldy #0
        ldx mvlen+1
        beq .zr
.zp     sta (mvdst),y
        iny
        bne .zp
        inc mvdst+1
        dex
        bne .zp
.zr     ldx mvlen
        beq .x
.zl     sta (mvdst),y
        iny
        dex
        bne .zl
.x      rts

;======================================================================
; record allocation
;======================================================================
!zone recalloc
; ptr2 = FREESTK + 2*freecnt
free_ptr
        lda freecnt
        asl
        sta ptr2
        lda freecnt+1
        rol
        sta ptr2+1
        clc
        lda ptr2
        adc #<FREESTK
        sta ptr2
        lda ptr2+1
        adc #>FREESTK
        sta ptr2+1
        rts

; new record number -> rec; C=1 if the REL file is full
rec_alloc
        lda #0
        sta newhigh
        lda freecnt
        ora freecnt+1
        beq .new
        lda freecnt
        bne +
        dec freecnt+1
+       dec freecnt
        jsr free_ptr
        ldy #0
        lda (ptr2),y
        sta rec
        iny
        lda (ptr2),y
        sta rec+1
        clc
        rts
.new    lda hwm
        and hwm+1
        cmp #$ff
        beq .full
        lda hwm
        sta rec
        lda hwm+1
        sta rec+1
        inc hwm
        bne +
        inc hwm+1
+       lda #1
        sta newhigh
        clc
        rts
.full   sec
        rts

; give record 'rec' back (dropped if the free stack is full)
rec_free
        lda rec
        ora rec+1
        beq .x
        lda freecnt
        cmp #<FREEMAX
        lda freecnt+1
        sbc #>FREEMAX
        bcs .x
        jsr free_ptr
        ldy #0
        lda rec
        sta (ptr2),y
        iny
        lda rec+1
        sta (ptr2),y
        lda freecnt             ; lowest free list slot changed
        cmp fdirty
        lda freecnt+1
        sbc fdirty+1
        bcs +
        lda freecnt
        sta fdirty
        lda freecnt+1
        sta fdirty+1
+       inc freecnt
        bne .x
        inc freecnt+1
.x      rts

;======================================================================
; current line buffer (LBUF holds line lbline)
;======================================================================
; load line n1 into LBUF (commits the previous line first)
!zone lb_load
lb_load lda n1
        pha
        lda n1+1
        pha
        jsr lb_commit
        pla
        sta n1+1
        sta lbline+1
        pla
        sta n1
        sta lbline
        jsr get_rec
        lda rec
        ora rec+1
        beq .empty
        jsr cache_get
        ldy #0
.c      lda (ptr1),y
        sta LBUF,y
        iny
        cpy #RECLEN
        bne .c
        beq .f
.empty  lda #0
        sta LBUF
        sta LBUF+1
.f      lda #1
        sta lbvalid
        lda #0
        sta lbdirty
        rts

; write LBUF back if it changed (copy-on-write if undo needs the
; old record); new lines (record 0) are always written
!zone lb_commit
lb_commit
        lda lbvalid
        bne +
        rts
+       lda lbline
        sta n1
        lda lbline+1
        sta n1+1
        jsr get_rec
        lda lbdirty
        bne .w
        lda rec
        ora rec+1
        bne .x
.w      lda rec
        ora rec+1
        beq .alloc
        jsr rec_protected
        bcc .write
.alloc  jsr rec_alloc
        bcs .full
        lda lbline
        sta n1
        lda lbline+1
        sta n1+1
        jsr set_rec
.write  lda #<LBUF
        sta ptr4
        lda #>LBUF
        sta ptr4+1
        lda LBUF+1
        clc
        adc #2
        sta wlen
        jsr rec_write
        lda newhigh
        beq +
        jsr check_write
+       lda #<LBUF
        sta ptr4
        lda #>LBUF
        sta ptr4+1
        jsr cache_put
        lda #0
        sta lbdirty
.x      rts
.full   ldx #<m_relfull
        ldy #>m_relfull
        jmp msg_set

; C=1 if record 'rec' is held by the undo list
!zone rec_protected
rec_protected
        lda uvalid
        beq .no
        lda #<UNDOL
        sta ptr3
        lda #>UNDOL
        sta ptr3+1
        lda uold
        sta n3
        lda uold+1
        sta n3+1
.l      lda n3
        ora n3+1
        beq .no
        ldy #0
        lda (ptr3),y
        cmp rec
        bne .n
        iny
        lda (ptr3),y
        cmp rec+1
        beq .yes
.n      clc
        lda ptr3
        adc #2
        sta ptr3
        bcc +
        inc ptr3+1
+       lda n3
        bne +
        dec n3+1
+       dec n3
        jmp .l
.no     clc
        rts
.yes    sec
        rts

;======================================================================
; changes and undo
;
; A change replaces lines [uline, uline+uold) by [uline, uline+unew).
; The old index entries are kept in UNDOL and their records are never
; overwritten while the undo is possible, so 'u' just swaps the
; entries back (and again for redo).
;======================================================================
; begin a change of n2 lines at n1 (n1/n2 preserved)
!zone change_begin
change_begin
        lda n1
        sta cb_a
        lda n1+1
        sta cb_a+1
        lda n2
        sta cb_n
        lda n2+1
        sta cb_n+1
        jsr lb_commit
        jsr undo_commit
        jsr mark_change
        lda #1
        sta didchange
        lda #0
        sta uundone
        sta uvalid
        lda #<UNDOMAX
        cmp cb_n
        lda #>UNDOMAX
        sbc cb_n+1
        bcc .big
        lda cb_a
        sta uline
        sta n1
        lda cb_a+1
        sta uline+1
        sta n1+1
        lda cb_n
        sta uold
        asl
        sta mvlen
        lda cb_n+1
        sta uold+1
        rol
        sta mvlen+1
        lda nlines
        sta unl0
        lda nlines+1
        sta unl0+1
        lda curline
        sta ucl
        lda curline+1
        sta ucl+1
        lda curcol
        sta ucc
        jsr idx_ptr
        lda ptr2
        sta mvsrc
        lda ptr2+1
        sta mvsrc+1
        lda #<UNDOL
        sta mvdst
        lda #>UNDOL
        sta mvdst+1
        jsr move_fwd
        lda #1
        sta uvalid
.big    lda cb_a
        sta n1
        lda cb_a+1
        sta n1+1
        lda cb_n
        sta n2
        lda cb_n+1
        sta n2+1
        rts

; finish a change: commit the line, size the new range
!zone change_end
change_end
        jsr lb_commit
        lda uvalid
        beq .x
        clc
        lda uold
        adc nlines
        sta unew
        lda uold+1
        adc nlines+1
        sta unew+1
        sec
        lda unew
        sbc unl0
        sta unew
        lda unew+1
        sbc unl0+1
        sta unew+1
        lda #<UNDOMAX
        cmp unew
        lda #>UNDOMAX
        sbc unew+1
        bcs .x
        jsr undo_commit
.x      rts

; drop undo information, freeing records no longer used
!zone undo_commit
undo_commit
        lda uvalid
        bne +
        rts
+       lda #0
        sta uvalid
        lda #<UNDOL
        sta uptr
        lda #>UNDOL
        sta uptr+1
        lda uold
        sta ucnt
        lda uold+1
        sta ucnt+1
.l      lda ucnt
        ora ucnt+1
        beq .x
        lda uptr
        sta ptr3
        lda uptr+1
        sta ptr3+1
        ldy #0
        lda (ptr3),y
        sta rec
        iny
        lda (ptr3),y
        sta rec+1
        jsr in_new_range
        bcs .skip
        jsr rec_free
.skip   clc
        lda uptr
        adc #2
        sta uptr
        bcc +
        inc uptr+1
+       lda ucnt
        bne +
        dec ucnt+1
+       dec ucnt
        jmp .l
.x      rts

!zone in_new_range
; C=1 if rec is in IDX[uline .. uline+unew)
in_new_range
        lda rec
        ora rec+1
        beq .yes
        lda uline
        sta n1
        lda uline+1
        sta n1+1
        jsr idx_ptr
        lda unew
        sta n3
        lda unew+1
        sta n3+1
.l      lda n3
        ora n3+1
        beq .no
        ldy #0
        lda (ptr2),y
        cmp rec
        bne .n
        iny
        lda (ptr2),y
        cmp rec+1
        beq .yes
.n      clc
        lda ptr2
        adc #2
        sta ptr2
        bcc +
        inc ptr2+1
+       lda n3
        bne +
        dec n3+1
+       dec n3
        jmp .l
.no     clc
        rts
.yes    sec
        rts

; swap the undo range with the current one (undo and redo)
!zone undo_swap
undo_swap
        jsr lb_commit
        sec                     ; growing? check room
        lda uold
        sbc unew
        sta n2
        lda uold+1
        sbc unew+1
        sta n2+1
        bcc .room
        clc
        lda nlines
        adc n2
        sta n3
        lda nlines+1
        adc n2+1
        sta n3+1
        lda #<MAXLINES
        cmp n3
        lda #>MAXLINES
        sbc n3+1
        bcs .room
        rts                     ; C=1: no room
.room   lda #0
        sta lbvalid
        jsr mark_change
        lda uold                ; swk = min(uold, unew)
        sta swk
        lda uold+1
        sta swk+1
        lda unew
        cmp uold
        lda unew+1
        sbc uold+1
        bcs +
        lda unew
        sta swk
        lda unew+1
        sta swk+1
+       lda uline
        sta n1
        lda uline+1
        sta n1+1
        jsr idx_ptr
        lda #<UNDOL
        sta ptr3
        lda #>UNDOL
        sta ptr3+1
.sw     lda swk
        ora swk+1
        beq .swd
        ldy #0
        lda (ptr2),y
        tax
        lda (ptr3),y
        sta (ptr2),y
        txa
        sta (ptr3),y
        iny
        lda (ptr2),y
        tax
        lda (ptr3),y
        sta (ptr2),y
        txa
        sta (ptr3),y
        clc
        lda ptr2
        adc #2
        sta ptr2
        bcc +
        inc ptr2+1
+       clc
        lda ptr3
        adc #2
        sta ptr3
        bcc +
        inc ptr3+1
+       lda swk
        bne +
        dec swk+1
+       dec swk
        jmp .sw
.swd    lda uold
        cmp unew
        bne .ne
        lda uold+1
        cmp unew+1
        bne .ne
        jmp .done
.ne     lda unew
        cmp uold
        lda unew+1
        sbc uold+1
        bcs .shrink
        ; uold > unew: put back uold-unew entries at uline+unew
        clc
        lda uline
        adc unew
        sta n1
        lda uline+1
        adc unew+1
        sta n1+1
        sec
        lda uold
        sbc unew
        sta n2
        lda uold+1
        sbc unew+1
        sta n2+1
        jsr idx_insert
        jsr idx_ptr
        lda ptr2
        sta mvdst
        lda ptr2+1
        sta mvdst+1
        lda unew
        asl
        sta mvsrc
        lda unew+1
        rol
        sta mvsrc+1
        clc
        lda mvsrc
        adc #<UNDOL
        sta mvsrc
        lda mvsrc+1
        adc #>UNDOL
        sta mvsrc+1
        lda n2
        asl
        sta mvlen
        lda n2+1
        rol
        sta mvlen+1
        jsr move_fwd
        jmp .done
.shrink ; unew > uold: move the surplus entries into UNDOL
        clc
        lda uline
        adc uold
        sta n1
        lda uline+1
        adc uold+1
        sta n1+1
        sec
        lda unew
        sbc uold
        sta n2
        lda unew+1
        sbc uold+1
        sta n2+1
        jsr idx_ptr
        lda ptr2
        sta mvsrc
        lda ptr2+1
        sta mvsrc+1
        lda uold
        asl
        sta mvdst
        lda uold+1
        rol
        sta mvdst+1
        clc
        lda mvdst
        adc #<UNDOL
        sta mvdst
        lda mvdst+1
        adc #>UNDOL
        sta mvdst+1
        lda n2
        asl
        sta mvlen
        lda n2+1
        rol
        sta mvlen+1
        jsr move_fwd
        jsr idx_delete
.done   lda uold
        ldx unew
        sta unew
        stx uold
        lda uold+1
        ldx unew+1
        sta unew+1
        stx uold+1
        lda uline               ; swapped entries [uline, +min(uold,unew))
        sta n1
        lda uline+1
        sta n1+1
        lda uold
        sta n2
        lda uold+1
        sta n2+1
        lda unew
        cmp uold
        lda unew+1
        sbc uold+1
        bcs +
        lda unew
        sta n2
        lda unew+1
        sta n2+1
+       jsr dirty_range
        clc
        rts

; something is about to change: flag it, mark the cache unclean once
!zone mark_change
mark_change
        lda #1
        sta modified
        sta needsync
        lda #0
        sta syncfail
        sta drainfail
        lda diskclean
        beq .x
        jsr reu_routed          ; REU: written just before the first
        bcs .x                  ; drained record instead
        lda #0
        sta diskclean
        jsr write_header
.x      rts

;======================================================================
; yank register
;======================================================================
!zone yank
yank_reset
        lda #0
        sta yused
        sta yused+1
        sta ycount
        sta ycount+1
        sta ytype
        rts

; append record image (ptr1) to the register; C=1 if it does not fit
yank_rec
        ldy #1
        lda (ptr1),y
        clc
        adc #2
        sta t3
        clc
        lda yused
        adc t3
        sta n3
        lda yused+1
        adc #0
        sta n3+1
        lda #<YBSIZE
        cmp n3
        lda #>YBSIZE
        sbc n3+1
        bcc .ovf
        clc
        lda yused
        adc #<YBUF
        sta ptr3
        lda yused+1
        adc #>YBUF
        sta ptr3+1
        ldy #0
.c      lda (ptr1),y
        sta (ptr3),y
        iny
        cpy t3
        bne .c
        lda n3
        sta yused
        lda n3+1
        sta yused+1
        inc ycount
        bne +
        inc ycount+1
+       clc
        rts
.ovf    sec
        rts

!zone yank_lines
; yank lines l0..l1 linewise; C=1 if too big (register emptied)
yank_lines
        jsr yank_reset
        lda l0
        sta yl
        lda l0+1
        sta yl+1
.l      lda l1
        cmp yl
        lda l1+1
        sbc yl+1
        bcc .d
        lda yl
        sta n1
        lda yl+1
        sta n1+1
        jsr line_ptr_tmp
        jsr yank_rec
        bcs .ovf
        inc yl
        bne .l
        inc yl+1
        jmp .l
.d      lda #1
        sta ytype
        clc
        rts
.ovf    jsr yank_reset
        ldx #<m_ybig
        ldy #>m_ybig
        jsr msg_set
        sec
        rts

!zone yank_chars
; yank LBUF[cs..ce) characterwise
yank_chars
        jsr yank_reset
        ldx cs
        ldy #0
.c      cpx ce
        beq +
        lda LBUF+2,x
        sta YBUF,y
        inx
        iny
        bne .c
+       sty ycount
        lda #2
        sta ytype
        rts
