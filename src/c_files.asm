;======================================================================
; file names
;   fprefix/fplen : drive/partition/path part before ':' (may be empty)
;   fname/fnlen   : the SEQ file name (1..16)
;   relname       : cache name, fname+".vr" (long names: 10 chars,
;                   '~', 2 hex digits of a hash, ".vr")
;======================================================================
; parse a file spec from cmdbuf,x (to end) into wprefix/wname.
; C=1 if invalid.
!zone parse_spec
parse_spec
        lda #0
        sta wplen
        sta wnlen
        stx t3                  ; start
        ldy #$ff                ; last ':' position
.s      lda cmdbuf,x
        beq .e
        cmp #$3a
        bne +
        txa
        tay
+       inx
        bne .s
.e      stx t4                  ; end
        cpy #$ff
        beq .noprefix
        sty t5
        ldx t3
        ldy #0
.p      cpx t5
        beq .pd
        cpy #20
        bcs .bad
        lda cmdbuf,x
        sta wprefix,y
        iny
        inx
        bne .p
.pd     sty wplen
        inx                     ; skip ':'
        stx t3
.noprefix
        ldx t3
        ldy #0
.n      cpx t4
        beq .nd
        cpy #16
        bcs .bad
        lda cmdbuf,x
        cmp #$2c                ; no , * ? = in names
        beq .bad
        cmp #$2a
        beq .bad
        cmp #$3f
        beq .bad
        cmp #$3d
        beq .bad
        sta wname,y
        iny
        inx
        bne .n
.nd     sty wnlen
        cpy #0
        beq .bad
        clc
        rts
.bad    ldx #<m_badname
        ldy #>m_badname
        jsr msg_set
        sec
        rts

; make the parsed spec the current file
!zone use_spec
use_spec
        ldx #0
.p      lda wprefix,x
        sta fprefix,x
        inx
        cpx #20
        bne .p
        ldx #0
.n      lda wname,x
        sta fname,x
        inx
        cpx #16
        bne .n
        lda wplen
        sta fplen
        lda wnlen
        sta fnlen
        rts

!zone save_spec
; save / restore the current file spec (for :e on failure)
save_spec
        ldx #19
.s      lda fprefix,x
        sta oprefix,x
        dex
        bpl .s
        ldx #15
.t      lda fname,x
        sta oname,x
        dex
        bpl .t
        lda fplen
        sta oplen
        lda fnlen
        sta onlen
        rts

!zone restore_spec
restore_spec
        ldx #19
.s      lda oprefix,x
        sta fprefix,x
        dex
        bpl .s
        ldx #15
.t      lda oname,x
        sta fname,x
        dex
        bpl .t
        lda oplen
        sta fplen
        lda onlen
        sta fnlen
        rts

; build relname from fname
!zone make_relname
make_relname
        lda fnlen
        cmp #14
        bcs .long
        ldx #0
.c      cpx fnlen
        beq .sfx
        lda fname,x
        sta relname,x
        inx
        bne .c
.long   lda #0                  ; hash of the whole name
        sta t3
        ldx #0
.h      lda t3
        asl
        adc #0
        eor fname,x
        sta t3
        inx
        cpx fnlen
        bne .h
        ldx #0
.c2     lda fname,x
        sta relname,x
        inx
        cpx #10
        bne .c2
        lda #$7e                ; '~' (shows as pi)
        sta relname,x
        inx
        lda t3
        lsr
        lsr
        lsr
        lsr
        jsr hexdig
        sta relname,x
        inx
        lda t3
        and #$0f
        jsr hexdig
        sta relname,x
        inx
.sfx    ldy #0
.s      lda sfx_vr,y
        beq +
        sta relname,x
        inx
        iny
        bne .s
+       stx rnlen
        rts
sfx_vr  !pet ".vr", 0

hexdig  cmp #10
        bcc +
        adc #ka-10-1
        rts
+       ora #$30
        rts

;----------------------------------------------------------------------
; namebuf builders
!zone namebuf
nb_reset
        lda #0
        sta namelen
        rts
nb_chr  ldx namelen
        sta namebuf,x
        inc namelen
        rts
; zero terminated string X/Y
nb_str  stx mptr
        sty mptr+1
        ldy #0
.l      lda (mptr),y
        beq .x
        jsr nb_chr
        iny
        bne .l
.x      rts
!zone nb_prefix
; "prefix:" if there is a prefix (force: always add ':')
nb_prefix
        ldy #0
.l      cpy fplen
        beq +
        lda fprefix,y
        jsr nb_chr
        iny
        bne .l
+       lda fplen
        beq .x
        lda #$3a
        jmp nb_chr
.x      rts
nb_prefix_colon
        ldy #0
.l2     cpy fplen
        beq +
        lda fprefix,y
        jsr nb_chr
        iny
        bne .l2
+       lda #$3a
        jmp nb_chr
nb_fname
        ldy #0
.l3     cpy fnlen
        beq .x3
        lda fname,y
        jsr nb_chr
        iny
        bne .l3
.x3     rts
nb_relname
        ldy #0
.l4     cpy rnlen
        beq .x4
        lda relname,y
        jsr nb_chr
        iny
        bne .l4
.x4     rts

; namebuf -> command channel
nb_send ldx #0
.c      cpx namelen
        beq +
        lda namebuf,x
        sta dcmd,x
        inx
        bne .c
+       jmp send_cmd

;======================================================================
; channels
;======================================================================
!zone open_cmd
open_cmd
        lda files_open
        and #1
        bne .ok
        jsr nb_reset
        lda #LF_CMD
        jsr open_lf
        bcs .e
        lda files_open
        ora #1
        sta files_open
        jsr read_err
        bcs .dnp
.ok     clc
        rts
.dnp    lda #LF_CMD
        jsr CLOSE
        lda files_open
        and #$fe
        sta files_open
.e      ldx #<m_devnp
        ldy #>m_devnp
        jsr msg_set
        sec
        rts

; open the REL cache file (created if missing)
!zone open_rel
open_rel
        jsr nb_reset
        jsr nb_prefix
        jsr nb_relname
        ldx #<s_rel
        ldy #>s_rel
        jsr nb_str
        lda #RECLEN
        jsr nb_chr
        lda #LF_REL
        jsr open_lf
        lda files_open          ; (marked open even on an error: the
        ora #2                  ; KERNAL may keep the table entry)
        sta files_open
        bcs .ke
        jsr read_err
        bcs .e
        beq .ok
.e      jsr msg_err
        jsr close_rel
        sec
        rts
.ok     clc
        rts
.ke     ldx #<m_ioerr
        ldy #>m_ioerr
        jsr msg_set
        jsr close_rel
        sec
        rts


close_rel
        lda files_open
        and #2
        beq +
        lda #LF_REL
        jsr CLOSE
        lda files_open
        and #$fd
        sta files_open
+       rts

close_seq
        lda files_open
        and #4
        beq +
        lda #LF_SEQ
        jsr CLOSE
        lda files_open
        and #$fb
        sta files_open
+       rts

close_all
        jsr CLRCHN
        jsr close_seq
        jsr close_rel
        lda files_open
        and #1
        beq +
        lda #LF_CMD
        jsr CLOSE
        lda #0
        sta files_open
+       rts

;======================================================================
; open a file: load the REL cache or build it from the SEQ file
; C=1 on failure (message set)
;======================================================================
!zone open_session
open_session
        lda reu_on
        beq +
        jsr reu_newfile_j
+       lda #0
        sta havefile
        sta ioerr
        jsr open_cmd
        bcc +
        rts
+       jsr make_relname
        jsr open_rel
        bcc +
        rts
+       ldx #<m_opening
        ldy #>m_opening
        jsr msg_now
        lda #REC_HDR
        sta rec
        lda #0
        sta rec+1
        lda #<TMPBUF
        sta ptr4
        lda #>TMPBUF
        sta ptr4+1
        jsr rel_read
        jsr read_err            ; 50: record not present -> new cache
        cmp #50
        beq .build
        lda TMPBUF
        cmp #$ff                ; empty record: new cache
        beq .build
        ldx #3                  ; magic
.mg     lda TMPBUF+H_MAGIC,x
        cmp magic,x
        bne .foreign
        dex
        bpl .mg
        lda TMPBUF+H_NLEN       ; name must match
        cmp fnlen
        bne .clash
        tax
        beq .clash
        dex
.nm     lda TMPBUF+H_NAME,x
        cmp fname,x
        bne .clash
        dex
        bpl .nm
        lda TMPBUF+H_VER        ; layout must match, else rebuild
        cmp #VERSION
        bne .build
        lda TMPBUF+H_IDXR
        cmp #IDXRECS
        bne .build
        lda TMPBUF+H_FREER
        cmp #FREERECS
        bne .build
        jsr load_state
        bcs .build
        jmp session_ready
.build  jsr build_cache
        bcc session_ready
        rts
.foreign
        lda #0
        sta msglen
        jsr nb_relname_msg
        ldx #<m_foreign
        ldy #>m_foreign
        jsr msg_add
        jsr close_rel
        sec
        rts
.clash  lda #0
        sta msglen
        jsr nb_relname_msg
        ldx #<m_clash
        ldy #>m_clash
        jsr msg_add
        jsr close_rel
        sec
        rts
; editor state after a successful load or build
session_ready
        jsr cache_init
        lda #0
        sta lbvalid
        sta lbdirty
        sta uvalid
        sta uundone
        sta mode
        sta rdcur
        sta kqlen
        sta kqpos
        lda #1
        sta havefile
        lda curcol
        sta wantcol
        jsr fix_cursor_line
        jsr info_msg
        lda diskclean
        bne +
        ldx #<m_unclean
        ldy #>m_unclean
        jsr msg_add
+       lda #0
        sta rdfrom
        jsr df_poll
        clc
        rts

nb_relname_msg
        ldy #0
.r      cpy rnlen
        beq +
        lda relname,y
        jsr msg_chr
        iny
        bne .r
+       rts

; '"name" 123 lines [modified]'
!zone info_msg
info_msg
        lda #0
        sta msglen
        jsr msg_fname
        lda #$20
        jsr msg_chr
        lda nlines
        sta n1
        lda nlines+1
        sta n1+1
        jsr msg_num
        ldx #<m_lines
        ldy #>m_lines
        jsr msg_add
        lda modified
        beq +
        ldx #<m_modif
        ldy #>m_modif
        jsr msg_add
+       rts

; curline/topline sanity after loading
!zone fix_cursor_line
fix_cursor_line
        lda curline
        cmp nlines
        lda curline+1
        sbc nlines+1
        bcc +
        lda #0
        sta curline
        sta curline+1
        sta curcol
+       lda topline
        cmp nlines
        lda topline+1
        sbc nlines+1
        bcc +
        lda curline
        sta topline
        lda curline+1
        sta topline+1
+       rts

;----------------------------------------------------------------------
; load the editor state from the header in TMPBUF and the index and
; free list records.  C=1 if the header is not plausible.
!zone load_state
load_state
        lda TMPBUF+H_NLINES
        sta nlines
        lda TMPBUF+H_NLINES+1
        sta nlines+1
        ora nlines
        bne +
        jmp .bad
+       lda #<MAXLINES
        cmp nlines
        lda #>MAXLINES
        sbc nlines+1
        bcs +
        jmp .bad
+       lda TMPBUF+H_FREEC
        sta freecnt
        lda TMPBUF+H_FREEC+1
        sta freecnt+1
        lda #<FREEMAX
        cmp freecnt
        lda #>FREEMAX
        sbc freecnt+1
        bcc .bad
        lda TMPBUF+H_HWM
        sta hwm
        lda TMPBUF+H_HWM+1
        sta hwm+1
        lda TMPBUF+H_CLEAN
        sta diskclean
        lda TMPBUF+H_MOD
        sta modified
        lda TMPBUF+H_CURL
        sta curline
        lda TMPBUF+H_CURL+1
        sta curline+1
        lda TMPBUF+H_CURC
        sta curcol
        lda TMPBUF+H_TOPL
        sta topline
        lda TMPBUF+H_TOPL+1
        sta topline+1
        lda TMPBUF+H_LEFT
        sta leftcol
        ; index records
        lda #<IDX
        sta ptr4
        lda #>IDX
        sta ptr4+1
        lda #REC_IDX0
        sta rec
        lda #0
        sta rec+1
        lda nlines
        asl
        sta n3
        lda nlines+1
        rol
        sta n3+1
        jsr read_pages
        ; free list records
        lda #<FREESTK
        sta ptr4
        lda #>FREESTK
        sta ptr4+1
        lda #REC_FREE0
        sta rec
        lda #0
        sta rec+1
        lda freecnt
        asl
        sta n3
        lda freecnt+1
        rol
        sta n3+1
        jsr read_pages
        jsr pg_clear
        lda hwm                 ; records below hwm exist on disk
        sta dhwm
        lda hwm+1
        sta dhwm+1
        lda #0
        sta needsync
        clc
        rts
.bad    sec
        rts

; read records from rec into (ptr4) until n3 bytes are covered
read_pages
.l      lda n3
        ora n3+1
        beq .x
        jsr rel_read
        clc
        lda ptr4
        adc #<RECLEN
        sta ptr4
        bcc +
        inc ptr4+1
+       inc rec
        sec
        lda n3
        sbc #<RECLEN
        sta n3
        lda n3+1
        sbc #0
        sta n3+1
        bcs .l
        lda #0
        sta n3
        sta n3+1
.x      rts

;----------------------------------------------------------------------
; (re)build the cache from the SEQ file.  C=1 on failure.
!zone build_cache
build_cache
        lda #1                  ; REU: the new cache goes straight to
        sta wbypass             ; disk
        jsr build_cache2
        php
        lda #0
        sta wbypass
        lda hwm
        sta dhwm
        lda hwm+1
        sta dhwm+1
        plp
        rts
build_cache2
        lda reu_on
        beq +
        jsr reu_newfile_j
+       ldx #<m_building
        ldy #>m_building
        jsr msg_now
        jsr close_rel           ; scratch and re-create the REL file
        jsr nb_reset
        lda #ks
        jsr nb_chr
        jsr nb_prefix_colon
        jsr nb_relname
        jsr nb_send
        jsr read_err
        jsr open_rel
        bcc +
        rts
+       lda #0
        sta nlines
        sta nlines+1
        sta freecnt
        sta freecnt+1
        sta curline
        sta curline+1
        sta curcol
        sta topline
        sta topline+1
        sta leftcol
        sta modified
        sta newfile
        sta lbvalid
        sta uvalid
        lda #<REC_LINE0
        sta hwm
        lda #>REC_LINE0
        sta hwm+1
        jsr pg_clear
        ; open the SEQ file
        jsr nb_reset
        jsr nb_prefix
        jsr nb_fname
        ldx #<s_seqr
        ldy #>s_seqr
        jsr nb_str
        lda #LF_SEQ
        jsr open_lf
        bcs .ioe
        lda files_open
        ora #4
        sta files_open
        jsr read_err
        bcs .err
        cmp #62
        beq .new
        cmp #0
        bne .err
        jsr import
        php
        jsr close_seq
        plp
        bcs .fail
        lda nlines
        ora nlines+1
        bne .done
        beq .empty
.new    lda #1
        sta newfile
        jsr close_seq
.empty  lda #1                  ; one empty line
        sta nlines
        lda #0
        sta nlines+1
        lda #0
        sta rec
        sta rec+1
        sta n1
        sta n1+1
        jsr set_rec
.done   lda #0
        sta idxdirty
        sta idxdirty+1
        sta diskclean
        jsr sync
        lda ioerr
        bne .fail
        clc
        rts
.err    jsr msg_err
        jsr close_seq
.fail   jsr close_rel
        sec
        rts
.ioe    ldx #<m_ioerr
        ldy #>m_ioerr
        jsr msg_set
        jmp .fail

; read the SEQ file line by line into REL records
!zone import
import  lda #0
        sta pendf
        sta pendeof
        sta ieof
.line   lda ieof
        beq +
        jmp .done
+       ldy #0
        lda pendf
        beq .nopend
        lda pendb
        sta LBUF+2
        ldy #1
        lda #0
        sta pendf
        lda pendeof
        beq .nopend
        sty ilen                ; the pending byte ended the file
        lda #F_NOCR
        sta iflag
        lda #1
        sta ieof
        jmp .emit
.nopend sty ilen
        ldx #LF_SEQ
        jsr CHKIN
        lda #0
        sta STATUS
.rd     jsr CHRIN
        sta t3
        lda STATUS
        sta t4
        and #$83                ; timeout / not present: no byte
        bne .nob
        lda t3
        cmp #$0d
        beq .cr
        ldy ilen
        cpy #LINEMAX
        bcs .full
        sta LBUF+2,y
        inc ilen
        lda t4
        and #$40
        bne .eofl
        jmp .rd
.cr     lda #0
        sta iflag
        lda t4
        and #$40
        beq .emit
        lda #1
        sta ieof
        bne .emit
.full   lda t3                  ; line full: byte goes to the next line
        sta pendb
        lda #1
        sta pendf
        lda #F_NOCR
        sta iflag
        lda t4
        and #$40
        beq .emit
        lda #1
        sta pendeof
        bne .emit
.eofl   lda #F_NOCR             ; last line without CR
        sta iflag
        lda #1
        sta ieof
        bne .emit
.nob    lda #1
        sta ieof
        lda ilen
        bne .eofl
        jsr CLRCHN
        jmp .done
.emit   jsr CLRCHN
        lda iflag
        sta LBUF
        lda ilen
        sta LBUF+1
        lda nlines
        cmp #<MAXLINES
        lda nlines+1
        sbc #>MAXLINES
        bcs .toobig
        lda hwm
        sta rec
        lda hwm+1
        sta rec+1
        inc hwm
        bne +
        inc hwm+1
+       lda #<LBUF
        sta ptr4
        lda #>LBUF
        sta ptr4+1
        lda ilen
        clc
        adc #2
        sta wlen
        jsr rec_write
        lda nlines
        sta n1
        lda nlines+1
        sta n1+1
        jsr set_rec
        inc nlines
        bne +
        inc nlines+1
+       lda nlines
        and #$1f
        bne .nx
        jsr check_write         ; disk full?
        lda ioerr
        bne .fail
        jsr progress
.nx     jmp .line
.done   jsr check_write
        lda ioerr
        bne .fail
        clc
        rts
.toobig ldx #<m_toobig
        ldy #>m_toobig
        jsr msg_set
.fail   sec
        rts

; "reading 1234" style progress (msgbuf prefix kept in progtxt)
!zone progress
progress
        ldx #<m_reading
        ldy #>m_reading
        jsr msg_set
        lda nlines
        sta n1
        lda nlines+1
        sta n1+1
        jsr msg_num
        jmp msg_show

;======================================================================
; sync: write index, free list and header so the REL file holds the
; current state.  C=1 on drive error (message set).
;======================================================================
!zone sync
; Brings the REL file up to date with RAM: the current line, the
; index records that changed, the changed part of the free list and
; the header (marked clean).  C=1 on a drive error (message set).
sync    jsr lb_commit
        lda #$ff                ; first index record touched by a move
        sta spage
        lda idxdirty
        and idxdirty+1
        cmp #$ff
        beq +
        lda idxdirty
        sta d127
        lda idxdirty+1
        sta d127+1
        jsr div127
        sta spage
+       lda nlines
        asl
        sta sbytes
        lda nlines+1
        rol
        sta sbytes+1
        lda #<IDX
        sta ptr4
        lda #>IDX
        sta ptr4+1
        lda #REC_IDX0
        sta rec
        lda #0
        sta rec+1
        sta spg
.ip     lda sbytes
        ora sbytes+1
        beq .free
        lda spg
        cmp spage
        bcs .w
        jsr pg_test
        beq .nx
.w      jsr write_page
.nx     jsr next_page
        jmp .ip
.free   lda #$ff                ; free list: records from the lowest
        sta spage               ; changed slot up to the top
        lda fdirty
        and fdirty+1
        cmp #$ff
        beq .hdr
        lda fdirty
        sta d127
        lda fdirty+1
        sta d127+1
        jsr div127
        sta spage
        lda freecnt
        asl
        sta sbytes
        lda freecnt+1
        rol
        sta sbytes+1
        lda #<FREESTK
        sta ptr4
        lda #>FREESTK
        sta ptr4+1
        lda #REC_FREE0
        sta rec
        lda #0
        sta rec+1
        sta spg
.fp     lda sbytes
        ora sbytes+1
        beq .hdr
        lda spg
        cmp spage
        bcc +
        jsr write_page
+       jsr next_page
        jmp .fp
.hdr    jsr reu_routed          ; REU: header after the queue drains
        bcc .dh
        lda #1
        sta hdrdirty
        jmp .ok
.dh     lda #1
        sta diskclean
        jsr write_header
        jsr read_err
        bcs .err
        cmp #0
        beq .ok
        cmp #50
        beq .ok
.err    jsr msg_err
        lda #1
        sta ioerr
        sec
        rts
.ok     jsr pg_clear
        lda #0
        sta needsync
        clc
        rts

; write the 254 byte page at (ptr4) to record rec, only up to its
; last non-zero byte (the drive pads the record with zeros)
write_page
        ldy #RECLEN-1
.l      lda (ptr4),y
        bne .f
        dey
        bne .l
.f      iny
        sty wlen
        jmp rec_write

; advance ptr4/rec/spg by one page, sbytes down by 254 (not below 0)
next_page
        clc
        lda ptr4
        adc #RECLEN
        sta ptr4
        bcc +
        inc ptr4+1
+       inc rec
        inc spg
        sec
        lda sbytes
        sbc #RECLEN
        sta sbytes
        lda sbytes+1
        sbc #0
        sta sbytes+1
        bcs +
        lda #0
        sta sbytes
        sta sbytes+1
+       rts

; write the header record (clean flag = diskclean); rec preserved
!zone write_header
write_header
        lda rec
        pha
        lda rec+1
        pha
        ldx #3
.m      lda magic,x
        sta hdrbuf+H_MAGIC,x
        dex
        bpl .m
        lda #VERSION
        sta hdrbuf+H_VER
        lda #IDXRECS
        sta hdrbuf+H_IDXR
        lda #FREERECS
        sta hdrbuf+H_FREER
        lda nlines
        sta hdrbuf+H_NLINES
        lda nlines+1
        sta hdrbuf+H_NLINES+1
        lda hwm
        sta hdrbuf+H_HWM
        lda hwm+1
        sta hdrbuf+H_HWM+1
        lda freecnt
        sta hdrbuf+H_FREEC
        lda freecnt+1
        sta hdrbuf+H_FREEC+1
        lda diskclean
        sta hdrbuf+H_CLEAN
        lda modified
        sta hdrbuf+H_MOD
        lda curline
        sta hdrbuf+H_CURL
        lda curline+1
        sta hdrbuf+H_CURL+1
        lda curcol
        sta hdrbuf+H_CURC
        lda topline
        sta hdrbuf+H_TOPL
        lda topline+1
        sta hdrbuf+H_TOPL+1
        lda leftcol
        sta hdrbuf+H_LEFT
        lda fnlen
        sta hdrbuf+H_NLEN
        ldx #15
.n      lda fname,x
        sta hdrbuf+H_NAME,x
        dex
        bpl .n
        lda #<hdrbuf
        sta ptr4
        lda #>hdrbuf
        sta ptr4+1
        lda #H_END
        sta wlen
        lda #REC_HDR
        sta rec
        lda #0
        sta rec+1
        jsr rel_write
        pla
        sta rec+1
        pla
        sta rec
        rts

;======================================================================
; write the buffer to a SEQ file.  namebuf holds "@...:name,s,w".
; C=1 on failure (message set)
;======================================================================
!zone write_seq
write_seq
        jsr lb_commit
        ldx #<m_writing
        ldy #>m_writing
        jsr msg_now
        lda #LF_SEQ
        jsr open_lf
        bcc +
        jmp .ke
+       lda files_open
        ora #4
        sta files_open
        jsr read_err
        bcs .er
        beq +
.er     jsr msg_err
        jsr close_seq
        sec
        rts
+       lda #0
        sta cl
        sta cl+1
        sta wbytes
        sta wbytes+1
        sta wbytes+2
.l      lda cl
        cmp nlines
        lda cl+1
        sbc nlines+1
        bcs .end
        lda cl
        sta n1
        lda cl+1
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
        sta t5
        ldy #0
        lda (ptr1),y
        sta t6
        ldx #LF_SEQ
        jsr CHKOUT
        ldy #0
.c      cpy t5
        beq .eol
        lda (ptr2),y
        jsr CHROUT
        iny
        bne .c
.eol    tya
        clc
        adc wbytes
        sta wbytes
        bcc +
        inc wbytes+1
        bne +
        inc wbytes+2
+       lda t6
        and #F_NOCR
        bne +
        lda #$0d
        jsr CHROUT
        inc wbytes
        bne +
        inc wbytes+1
        bne +
        inc wbytes+2
+       jsr CLRCHN
        inc cl
        bne +
        inc cl+1
+       jmp .l
.end    jsr close_seq
        jsr read_err
        bcs .er2
        beq .ok
.er2    jsr msg_err
        sec
        rts
.ok     clc
        rts
.ke     ldx #<m_ioerr
        ldy #>m_ioerr
        jsr msg_set
        sec
        rts

; :w for the current file
!zone write_current
write_current
        jsr nb_reset
        lda #$40                ; '@'
        jsr nb_chr
        jsr nb_prefix_colon     ; "@:" or "@prefix:"
        jsr nb_fname
        ldx #<s_seqw
        ldy #>s_seqw
        jsr nb_str
        jsr write_seq
        bcc +
        rts
+       lda #0
        sta modified
        jsr sync_all
        bcs +
        jsr written_msg
        clc
+       rts

written_msg
        lda #0
        sta msglen
        jsr msg_fname
        lda #$20
        jsr msg_chr
        lda nlines
        sta n1
        lda nlines+1
        sta n1+1
        jsr msg_num
        lda #kl
        jsr msg_chr
        lda #$2c
        jsr msg_chr
        lda #$20
        jsr msg_chr
        lda wbytes+2            ; show bytes (up to 65535, else "+")
        beq +
        lda #$2b
        jsr msg_chr
        jmp ++
+       lda wbytes
        sta n1
        lda wbytes+1
        sta n1+1
        jsr msg_num
++      ldx #<m_written
        ldy #>m_written
        jmp msg_add

;======================================================================
; free blocks on the disk, for the header
;======================================================================
; Opens "$prefix:" plus a name no file has, on secondary address 0: the
; drive sends the header line, no file lines and "blocks free", whose
; line number is the count. dfstate: 0 not read, 1 dfree valid, 2 failed.
!zone df_poll
df_poll
        sei                     ; dftime = the jiffy clock
        lda JIFFY
        sta dftime
        lda JIFFYM
        sta dftime+1
        lda JIFFYH
        sta dftime+2
        cli
        lda #2
        sta dfstate
        jsr nb_reset
        lda #$24                ; '$'
        jsr nb_chr
        jsr nb_prefix_colon
        lda #$01                ; a name no one types
        jsr nb_chr
        lda #LF_DIR
        ldx dev
        ldy #0
        jsr SETLFS
        lda namelen
        ldx #<namebuf
        ldy #>namebuf
        jsr SETNAM
        jsr OPEN                ; (on failure the KERNAL may keep the
        bcs .close              ; table entry: close it anyway)
        ldx #LF_DIR
        jsr CHKIN
        bcs .close
        lda #0
        sta STATUS
        sta dfch
        jsr CHRIN               ; load address
        jsr CHRIN
.line   jsr CHRIN               ; link, 0 0 ends the listing
        tay
        jsr CHRIN
        bne +
        tya
        beq .end
+       jsr CHRIN               ; line number
        sta dfree
        jsr CHRIN
        sta dfree+1
        jsr CHRIN               ; text up to a 0, first character kept
        sta dfch
.txt    tax
        beq .line
        lda STATUS
        bne .end
        jsr CHRIN
        jmp .txt
.end    jsr CLRCHN
.close  lda #LF_DIR
        jsr CLOSE
        lda dfch                ; the last line must be "blocks free"
        cmp #$42                ; 'b'
        bne .x
        dec dfstate
.x      rts

; from getkey during a pause: read the count again after 5 minutes
!zone df_idle
df_idle lda havefile
        beq .x
        sei                     ; elapsed = TI - dftime
        lda JIFFY
        sec
        sbc dftime
        tax
        lda JIFFYM
        sbc dftime+1
        tay
        lda JIFFYH
        sbc dftime+2
        cli
        bcc .due                ; the clock went past midnight
        bne .due
        cpx #<DFJIF
        tya
        sbc #>DFJIF
        bcc .x
.due    ldx #<df_poll
        ldy #>df_poll
        jmp idle_run
.x      rts
