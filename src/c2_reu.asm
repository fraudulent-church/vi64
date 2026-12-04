;======================================================================
; REU glue in the main program.  Everything else REU related lives in
; the REU block at CREG (src/f_reu.asm), which is only called when
; reu_on is set; without an REU those pages are record cache.
;======================================================================
; called once at start: decide the cache layout, find the REU
!zone reu_setup
reu_setup
        lda #>CREG              ; no REU: the whole area is cache
        sta cbase
        lda #TOTSLOTS
        sta cslots
        lda #0
        sta reu_on
        sta reustale
        ldx #3                  ; is the REU code in place?
.m      lda reu_magic,x
        cmp magic_reu,x
        bne .gone
        dex
        bpl .m
        jsr reu_detect_j
        lda halfb
        beq .x
        lda #1
        sta reu_on
        lda #>(CREG+REUPAGES*256) ; REU: code first, cache after it
        sta cbase
        lda #TOTSLOTS-REUPAGES
        sta cslots
        jmp reu_init_j
.gone   lda #$5a                ; overwritten (run again after a session
        sta REUREG+2            ; without REU): only say so if there is
        lda REUREG+2            ; one now
        cmp #$5a
        bne .x
        lda #$a5
        sta REUREG+2
        lda REUREG+2
        cmp #$a5
        bne .x
        lda #1
        sta reustale
.x      rts

; C=1 if record writes go to the REU write cache
!zone reu_routed
reu_routed
        clc
        lda reu_on
        beq +
        lda wbypass
        bne +
        sec
+       rts

; read record rec into (ptr4) (254 bytes): REU first, then the drive
; write record rec (wlen bytes at (ptr4)): to the REU write cache, or
; to the drive (and then into the REU read cache if there is one)
!zone rec_io
rec_read
        lda reu_on
        beq +
        jmp reu_read_j
+       jmp rel_read
rec_write
        lda reu_on
        beq +
        jmp reu_write_j
+       jmp rel_write

; bring the REL file on disk fully up to date (REU: drain everything)
!zone sync_all
sync_all
        jsr reu_routed
        bcs +
        jmp sync
+       jmp drain_all_j

; background work from getkey: call X/Y, then redraw the header,
; keeping the temporaries of the interrupted key wait
!zone idle_run
idle_run
        stx ivec
        sty ivec+1
        ldx #n1                 ; save $10-$24: n1 ... mptr ... t6
.s      lda $00,x
        pha
        inx
        cpx #t6+1
        bne .s
        jsr .call
        jsr draw_header
        ldx #t6
.r      pla
        sta $00,x
        dex
        cpx #n1-1
        bne .r
        rts
.call   jmp (ivec)

; waiting writes are dropped (the REL file is rebuilt)
!zone reu_discard
reu_discard
        lda reu_on
        beq +
        jmp wc_discard_j
+       rts

