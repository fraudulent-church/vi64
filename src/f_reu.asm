;======================================================================
; REU block
;
; Assembled at the start of the record cache area (CREG).  With an REU
; this is the REU driver; without one, main code never calls into it
; and its pages are handed to the record cache as extra slots.
;
; REU layout (B banks of 64K, H = halfb = B/2):
;   read cache   banks 0..H-1.  One 256 byte slot per record, direct
;                mapped: record r lives in bank (r_hi & H-1), page r_lo.
;                bytes 0-253 record, 254 epoch, 255 r_hi.  The epoch
;                changes with every file opened, so old slots miss.
;   write cache  banks H..B-1.
;     slots      all of it except the queue: W = H*256-64 slots of 256
;                bytes from bank H on; record r in slot r mod W.
;                bytes 0-253 data, 254-255 = r while the record waits
;                for the disk (0 = free).
;     queue      8192 record numbers, last 16K of the last bank (pages
;                $c0-$ff), in the order the records became dirty.
;                Drained oldest first.
;======================================================================
CREG     = (bss_end + 255) & $ff00
CEND     = $6600                    ; end of the record cache area
TOTSLOTS = (CEND - CREG) / 256      ; cache slots without an REU
RINGN    = 8192

* = CREG
reu_magic !pet "reu1"

;----------------------------------------------------------------------
; jump table used by the main program (only when reu_on)
reu_detect_j    jmp reu_detect
reu_init_j      jmp reu_init
reu_get_j       jmp reu_get
rc_put_j        jmp rc_put
wc_put_j        jmp wc_put
drain_step_j    jmp drain_step
drain_all_j     jmp drain_all
wc_discard_j    jmp wc_discard
reu_newfile_j   jmp reu_newfile
reu_banner_j    jmp reu_banner
reu_read_j      jmp reu_read
reu_write_j     jmp reu_write
reu_idle_j      jmp reu_idle
reu_hdr_j       jmp reu_hdr

;----------------------------------------------------------------------
; one DMA transfer.  A = $90 stash (C64 -> REU), $91 fetch (REU -> C64)
; dmac C64 address, dmar REU address lo/hi/bank, dmal length,
; dmafix $80 keeps the C64 address fixed (fill).  X clobbered.
!zone dma
dma     ldx dmac
        stx REUREG+2
        ldx dmac+1
        stx REUREG+3
        ldx dmar
        stx REUREG+4
        ldx dmar+1
        stx REUREG+5
        ldx dmar+2
        stx REUREG+6
        ldx dmal
        stx REUREG+7
        ldx dmal+1
        stx REUREG+8
        ldx dmafix
        stx REUREG+$0a
        sta REUREG+1            ; execute now (bit 4: no $ff00 trigger)
        rts

;----------------------------------------------------------------------
; detect: halfb = half the REU size in 64K banks, 0 if none or < 128K
!zone reu_detect
reu_detect
        lda #0
        sta halfb
        ldx #$5a                ; the REC address registers hold values
        ldy #$a5
        jsr .latch
        bne .x
        ldx #$a5
        ldy #$5a
        jsr .latch
        bne .x
        lda #0
        sta dmafix
        sta dmar
        sta dmar+1
        sta dmal+1
        lda #1
        sta dmal
        lda #<dscr
        sta dmac
        lda #>dscr
        sta dmac+1
        ldy #255                ; byte 0 of bank b := b, highest first:
.w      sty dscr                ; missing bank bits make banks alias
        sty dmar+2
        lda #$90
        jsr dma
        dey
        cpy #255
        bne .w
        ldy #0                  ; size = first bank not reading back
.r      lda #$ee
        sta dscr
        sty dmar+2
        lda #$91
        jsr dma
        cpy dscr
        bne .sz
        iny
        bne .r
        lda #128                ; all 256 banks: 16 MB
        bne .p2
.sz     tya
        lsr
        beq .x                  ; under 128K: not used
.p2     sta t4                  ; round down to a power of two
        lda #1
.pw     sta t3
        asl
        bcs .pd
        cmp t4
        beq .pw
        bcc .pw
.pd     lda t3
        sta halfb
.x      rts
.latch  stx REUREG+2
        sty REUREG+3
        cpx REUREG+2
        bne +
        cpy REUREG+3
+       rts

;----------------------------------------------------------------------
; set up after detection: masks, empty queue, all tags cleared
!zone reu_init
reu_init
        ldx halfb
        dex
        stx rbmask
        lda #<-64               ; wslots = halfb*256 - 64
        sta wslots
        ldx halfb
        dex
        stx wslots+1
        lda halfb               ; queue in the last bank
        asl
        sec
        sbc #1
        sta ringbank
        lda #0
        sta rhead
        sta rhead+1
        sta rtail
        sta rtail+1
        sta rcount
        sta rcount+1
        sta hdrdirty
        sta drainfail
        sta tagbuf
        sta tagbuf+1
        lda wslots              ; free every write slot
        sta ridx
        lda wslots+1
        sta ridx+1
        lda halfb
        jsr fill_tags
        jsr clear_rtags
        lda #1
        sta epoch
        rts

; mark every read slot empty (halfb*256 slots from bank 0)
clear_rtags
        lda #0
        sta ridx
        lda halfb
        sta ridx+1
        lda #0
; zero the tags (bytes 254-255) of ridx slots, from bank A page 0 on.
; Autoload keeps the registers between transfers, so each slot only
; needs its page (and bank) written: about 20 cycles a slot.
fill_tags
        sta dmar+2
        lda #0
        sta tagbuf
        sta tagbuf+1
        sta dmar+1
        sta REUREG+5
        sta REUREG+8
        sta REUREG+$0a
        lda #<tagbuf
        sta REUREG+2
        lda #>tagbuf
        sta REUREG+3
        lda #254
        sta REUREG+4
        lda dmar+2
        sta REUREG+6
        lda #2
        sta REUREG+7
.l      lda #$b0                ; stash, autoload, start now
        sta REUREG+1
        inc dmar+1
        lda dmar+1
        sta REUREG+5
        bne +
        inc dmar+2
        lda dmar+2
        sta REUREG+6
+       lda ridx
        bne +
        dec ridx+1
+       dec ridx
        lda ridx
        ora ridx+1
        bne .l
        rts

; a new file: the read cache must not answer for the old one
reu_newfile
        inc epoch
        bne +
        jsr clear_rtags
        lda #1
        sta epoch
+       rts

;----------------------------------------------------------------------
; REU addresses.  A = byte offset in the slot.
!zone reu_addr
rs_addr sta dmar                ; read slot of rec
        lda rec
        sta dmar+1
        lda rec+1
        and rbmask
        sta dmar+2
        rts
ws_addr sta dmar                ; write slot of rec: rec mod wslots
        lda #0                  ; (16 steps of shift and subtract)
        sta wrem
        sta wrem+1
        lda rec
        sta wq
        lda rec+1
        sta wq+1
        ldx #16
.d      asl wq
        rol wq+1
        rol wrem
        rol wrem+1
        lda wrem
        sec
        sbc wslots
        tay
        lda wrem+1
        sbc wslots+1
        bcc +
        sta wrem+1
        sty wrem
+       dex
        bne .d
        lda wrem
        sta dmar+1
        lda wrem+1
        clc
        adc halfb
        sta dmar+2
        rts
ring_addr                       ; queue entry ridx
        lda ridx
        asl
        sta dmar
        lda ridx+1
        rol
        clc
        adc #$c0
        sta dmar+1
        lda ringbank
        sta dmar+2
        rts

; 2 byte tag at dmar <-> tagbuf
get_tag lda #$91
        bne +
put_tag lda #$90
+       pha
        lda #<tagbuf
        sta dmac
        lda #>tagbuf
        sta dmac+1
        lda #2
        sta dmal
        lda #0
        sta dmal+1
        sta dmafix
        pla
        jmp dma

; 254 bytes from the slot at dmar to (ptr4)
get_data
        lda ptr4
        sta dmac
        lda ptr4+1
        sta dmac+1
        lda #RECLEN
        sta dmal
        lda #0
        sta dmal+1
        sta dmafix
        lda #$91
        jmp dma

; wlen bytes from (ptr4) to the slot at dmar (offset 0), then zeros
; up to byte 253 - the same padding the drive gives a record
put_data
        lda ptr4
        sta dmac
        lda ptr4+1
        sta dmac+1
        lda wlen
        sta dmal
        lda #0
        sta dmal+1
        sta dmafix
        lda #$90
        jsr dma
        lda wlen
        cmp #RECLEN
        bcs .x
        sta dmar
        lda #<zerob
        sta dmac
        lda #>zerob
        sta dmac+1
        lda #RECLEN
        sec
        sbc wlen
        sta dmal
        lda #$80
        sta dmafix
        lda #$90
        jsr dma
        lda #0
        sta dmafix
.x      rts

;----------------------------------------------------------------------
; read record rec into (ptr4): pending data first, then the read
; cache.  C=0 found, C=1 not in the REU.
!zone reu_get
reu_get lda #254
        jsr ws_addr
        jsr get_tag
        lda tagbuf
        cmp rec
        bne .rd
        lda tagbuf+1
        cmp rec+1
        bne .rd
        lda #0
        jsr ws_addr
        jmp .get
.rd     lda #254
        jsr rs_addr
        jsr get_tag
        lda tagbuf
        cmp epoch
        bne .miss
        lda tagbuf+1
        cmp rec+1
        bne .miss
        lda #0
        jsr rs_addr
.get    jsr get_data
        clc
        rts
.miss   sec
        rts

; put record rec (wlen bytes at (ptr4)) into the read cache
!zone rc_put
rc_put  lda #0
        jsr rs_addr
        jsr put_data
        lda epoch
        sta tagbuf
        lda rec+1
        sta tagbuf+1
        lda #254
        jsr rs_addr
        jmp put_tag

;----------------------------------------------------------------------
; write record rec (wlen bytes at (ptr4)) into the write cache.
; Another record in the same slot is written to disk first.  If the
; disk refuses, the record is written straight to disk instead.
!zone wc_put
wc_put  lda #254
        jsr ws_addr
        jsr get_tag
        lda tagbuf
        ora tagbuf+1
        beq .new
        lda tagbuf
        cmp rec
        bne .coll
        lda tagbuf+1
        cmp rec+1
        beq .data               ; already waiting: just replace the data
.coll   jsr evict
        bcs .direct
.new    jsr ring_push
        bcs .direct
.data   lda #0
        jsr ws_addr
        jsr put_data
        lda rec
        sta tagbuf
        lda rec+1
        sta tagbuf+1
        lda #254
        jsr ws_addr
        jsr put_tag
        jmp rc_put
.direct jsr hdr_unclean
        jsr rel_write
        jmp rc_put

; write the record in rec's slot (number in tagbuf) to disk
evict   lda rec
        pha
        lda rec+1
        pha
        lda ptr4
        pha
        lda ptr4+1
        pha
        lda wlen
        pha
        lda tagbuf
        sta rec
        lda tagbuf+1
        sta rec+1
        jsr disk_entry
        pla
        sta wlen
        pla
        sta ptr4+1
        pla
        sta ptr4
        pla
        sta rec+1
        pla
        sta rec
        rts                     ; C from disk_entry

; on disk the header must say "unclean" before any record changes
hdr_unclean
        lda diskclean
        beq +
        lda #0
        sta diskclean
        lda ptr4
        pha
        lda ptr4+1
        pha
        lda wlen
        pha
        jsr write_header
        pla
        sta wlen
        pla
        sta ptr4+1
        pla
        sta ptr4
+       rts

; write the waiting record rec from its slot to the REL file and free
; the slot.  C=1 on a drive error (message set, slot kept).
!zone disk_entry
disk_entry
        jsr hdr_unclean
        lda #<TMPBUF
        sta ptr4
        lda #>TMPBUF
        sta ptr4+1
        lda #0
        jsr ws_addr
        jsr get_data
        ldy #RECLEN-1           ; send only up to the last non-zero byte
.t      lda TMPBUF,y
        bne .f
        dey
        bne .t
.f      iny
        sty wlen
        jsr rel_write
        lda rec                 ; beyond the end of the file on disk:
        cmp dhwm                ; ask the drive whether it worked
        lda rec+1
        sbc dhwm+1
        bcc .ok
        jsr read_err
        bcs .err
        cmp #0
        beq .ext
        cmp #50
        bne .err
.ext    clc
        lda rec
        adc #1
        sta dhwm
        lda rec+1
        adc #0
        sta dhwm+1
.ok     lda #0
        sta tagbuf
        sta tagbuf+1
        lda #254
        jsr ws_addr
        jsr put_tag
        clc
        rts
.err    jsr msg_err
        lda #1
        sta drainfail
        sta ioerr
        sec
        rts

;----------------------------------------------------------------------
; queue of waiting record numbers
!zone ring
ring_push                       ; rec -> queue; C=1 if no room
        lda rcount
        cmp #<RINGN
        lda rcount+1
        sbc #>RINGN
        bcc ring_add
        jsr drain_keep          ; full: write the oldest one out
        lda drainfail
        beq ring_push
        sec
        rts
drain_keep                      ; drain_one, keeping rec/ptr4/wlen
        lda rec
        pha
        lda rec+1
        pha
        lda ptr4
        pha
        lda ptr4+1
        pha
        lda wlen
        pha
        jsr drain_one
        pla
        sta wlen
        pla
        sta ptr4+1
        pla
        sta ptr4
        pla
        sta rec+1
        pla
        sta rec
        rts
ring_add
        lda rtail
        sta ridx
        lda rtail+1
        sta ridx+1
        jsr ring_addr
        lda #$90
        jsr ring_xfer
        inc rtail
        bne +
        inc rtail+1
+       lda rtail               ; wrap (RINGN is a power of two)
        and #<(RINGN-1)
        sta rtail
        lda rtail+1
        and #>(RINGN-1)
        sta rtail+1
        inc rcount
        bne +
        inc rcount+1
+       clc
        rts
ring_pop                        ; oldest entry -> rec
        lda rhead
        sta ridx
        lda rhead+1
        sta ridx+1
        jsr ring_addr
        lda #$91
        jsr ring_xfer
        inc rhead
        bne +
        inc rhead+1
+       lda rhead
        and #<(RINGN-1)
        sta rhead
        lda rhead+1
        and #>(RINGN-1)
        sta rhead+1
        lda rcount
        bne +
        dec rcount+1
+       dec rcount
        rts
ring_xfer                       ; 2 bytes between rec and the queue
        pha
        lda #<rec
        sta dmac
        lda #>rec
        sta dmac+1
        lda #2
        sta dmal
        lda #0
        sta dmal+1
        sta dmafix
        pla
        jmp dma

; write the oldest waiting record to disk (stale queue entries, whose
; slot now holds another record, are skipped).  On a drive error the
; record goes back into the queue.
drain_one
.l      lda rcount
        ora rcount+1
        beq .x
        jsr ring_pop
        lda #254
        jsr ws_addr
        jsr get_tag
        lda tagbuf
        cmp rec
        bne .l
        lda tagbuf+1
        cmp rec+1
        bne .l
        jsr disk_entry
        bcc .x
        jsr ring_add
.x      rts

;----------------------------------------------------------------------
; one unit of write-behind work.  C=1 if there was nothing to do.
; rec, ptr4 and wlen are preserved.
!zone drain_step
drain_step
        lda rec
        pha
        lda rec+1
        pha
        lda ptr4
        pha
        lda ptr4+1
        pha
        lda wlen
        pha
        lda rcount
        ora rcount+1
        beq .hdr
        jsr drain_one
        clc
        bcc .out
.hdr    lda hdrdirty            ; queue empty: finish with the header,
        beq .idle               ; marked clean, once RAM is in sync
        lda needsync
        bne .idle
        lda #1
        sta diskclean
        jsr write_header
        jsr read_err
        bcs .e
        cmp #0
        beq +
        cmp #50
        bne .e
+       lda #0
        sta hdrdirty
        clc
        bcc .out
.e      jsr msg_err
        lda #1
        sta drainfail
        sta ioerr
        clc
        bcc .out
.idle   sec
.out    pla
        sta wlen
        pla
        sta ptr4+1
        pla
        sta ptr4
        pla
        sta rec+1
        pla
        sta rec
        rts

; everything in RAM and in the write cache to disk now.  C=1 on error.
!zone drain_all
drain_all
        lda #0
        sta drainfail
        jsr sync                ; RAM -> write cache (header last)
        bcs .e
.l      lda drainfail
        bne .e
        ldx #<m_flushing        ; "writing to disk n"
        ldy #>m_flushing
        jsr msg_set
        clc
        lda rcount
        adc hdrdirty
        sta n1
        lda rcount+1
        adc #0
        sta n1+1
        jsr msg_num
        jsr msg_show
        jsr drain_step
        bcc .l
        lda #0
        sta msglen
        lda drainfail
        bne .e
        clc
        rts
.e      sec
        rts

; forget everything waiting (the REL file is being rebuilt)
!zone wc_discard
wc_discard
.l      lda rcount
        ora rcount+1
        beq .d
        jsr ring_pop
        lda #0
        sta tagbuf
        sta tagbuf+1
        lda #254
        jsr ws_addr
        jsr put_tag
        jmp .l
.d      lda #0
        sta hdrdirty
        sta drainfail
        rts

;----------------------------------------------------------------------
; start-up screen line: "reu 512k: 256k read, 256k write cache"
!zone reu_banner
reu_banner
        lda #0
        sta msglen
        ldx #<m_reu
        ldy #>m_reu
        jsr msg_add
        lda halfb               ; size in K = halfb * 128
        jsr .kb
        asl n1
        rol n1+1
        jsr msg_num
        ldx #<m_reu2
        ldy #>m_reu2
        jsr msg_add
        lda halfb
        jsr .kb
        jsr msg_num
        ldx #<m_reu3
        ldy #>m_reu3
        jsr msg_add
        lda halfb
        jsr .kb
        jsr msg_num
        ldx #<m_reu4
        ldy #>m_reu4
        jmp msg_add
.kb     sta n1                  ; n1 = A * 64 (half size in K)
        lda #0
        sta n1+1
        ldx #6
.s      asl n1
        rol n1+1
        dex
        bne .s
        rts

;----------------------------------------------------------------------
; record I/O for rec_read / rec_write in the main program
!zone reu_read
reu_read                        ; REU first, then the drive
        jsr reu_get
        bcc .x
        jsr rel_read
        lda wlen
        pha
        lda #RECLEN
        sta wlen
        jsr rc_put
        pla
        sta wlen
.x      rts

!zone reu_write
reu_write                       ; to the write cache, or (wbypass) to
        lda wbypass             ; the drive and the read cache
        bne +
        jmp wc_put
+       jsr rel_write
        lda rec+1
        bne .rc
        lda rec
        cmp #REC_LINE0
        bcc .x
.rc     jmp rc_put
.x      rts

; called from getkey while the user pauses: one record to the disk
!zone reu_idle
reu_idle
        lda drainfail
        bne .x
        lda rcount
        ora rcount+1
        bne .go
        lda hdrdirty
        beq .x
        lda needsync
        bne .x
.go     ldx #<drain_step
        ldy #>drain_step
        jmp idle_run
.x      rts

; header: "reu n  ", n = free write-cache slots: the capacity (write
; slots, at most the queue length) less the records waiting for the disk
; (and the header). Goes down as lines change, back up as they drain;
; the full number means everything is on the disk.
!zone reu_hdr
reu_hdr ldx #<m_reu
        ldy #>m_reu
        jsr hdr_str
        clc                     ; n1 = waiting
        lda rcount
        adc hdrdirty
        sta n1
        lda rcount+1
        adc #0
        sta n1+1
        lda wslots              ; capacity
        ldx wslots+1
        cpx #>RINGN
        bcc +
        lda #<RINGN
        ldx #>RINGN
+       sec                     ; free = capacity - waiting, not below 0
        sbc n1
        sta n1
        txa
        sbc n1+1
        sta n1+1
        bcs +
        lda #0
        sta n1
        sta n1+1
+       jsr hdr_num
        lda #$20
        jsr hdr_chr
        jmp hdr_chr

m_reu     !pet "reu ", 0
m_reu2    !pet "k: ", 0
m_reu3    !pet "k read + ", 0
m_reu4    !pet "k write", 0
m_flushing !pet "writing to disk ", 0

reu_end
REUPAGES = (reu_end - CREG + 255) / 256
