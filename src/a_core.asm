;======================================================================
; vi64 - a vi-style 40-column screen editor for the Commodore 64
;
; SEQ files are edited through a REL file that acts as a persistent
; edit cache ("<name>.vr" next to the SEQ file).  Each text line lives
; in one 254-byte record; the line order is an index kept in RAM and
; mirrored in the REL file together with the editor state, so quitting
; and re-opening a file brings back the exact edit state.  The SEQ file
; is only written by :w (always as "@:name,s,w").
;
; Assemble with ACME:   acme vi64.asm      (writes vi64.prg)
;======================================================================
!to "vi64.prg", cbm
!cpu 6502

;---------------------------------------------------------------- KERNAL
SETLFS  = $ffba
SETNAM  = $ffbd
OPEN    = $ffc0
CLOSE   = $ffc3
CHKIN   = $ffc6
CHKOUT  = $ffc9
CLRCHN  = $ffcc
CHRIN   = $ffcf
CHROUT  = $ffd2
GETIN   = $ffe4
STOP    = $ffe1
STATUS  = $90
NDX     = $c6           ; number of keys in the keyboard buffer
JIFFYH  = $a0           ; jiffy clock TI, 60 per second
JIFFYM  = $a1
JIFFY   = $a2
LASTDEV = $ba
COLOR   = $0286
RPTFLAG = $028a
NMIVEC  = $0318
VICMEM  = $d018

SCREEN  = $0400
COLRAM  = $d800
TROWS   = 23            ; text rows on screen (rows 1-23)
HDRLN   = SCREEN        ; row 0: file name and RAM gauge
SROW    = 24            ; status / command row
STATLN  = SCREEN+40*SROW
TILDE   = $40           ; screen code shown on rows past end of file

;---------------------------------------------------------------- keys
K_STOP  = $03
K_RET   = $0d
K_DOWN  = $11
K_HOME  = $13
K_DEL   = $14
K_CTLV  = $16
K_RIGHT = $1d
K_ESC   = $5f           ; the back-arrow key acts as ESC
K_UP    = $91
K_LEFT  = $9d
K_CTLB  = $02
K_CTLD  = $04
K_CTLE  = $05
K_CTLF  = $06
K_CTLG  = $07
K_CTLL  = $0c
K_CTLR  = $12
K_CTLU  = $15
K_CTLY  = $19
K_POUND = $5c           ; toggles case (the C64 has no ~ key)
K_UPARR = $5e           ; the up-arrow key acts as ^

; unshifted letters (shown lowercase in the lower/upper charset)
ka = $41
kb = $42
kc = $43
kd = $44
ke = $45
kf = $46
kg = $47
kh = $48
ki = $49
kj = $4a
kk = $4b
kl = $4c
km = $4d
kn = $4e
ko = $4f
kp = $50
kq = $51
kr = $52
ks = $53
kt = $54
ku = $55
kv = $56
kw = $57
kx = $58
ky = $59
kz = $5a
; shifted letters (shown uppercase)
kA = $c1
kB = $c2
kC = $c3
kD = $c4
kE = $c5
kF = $c6
kG = $c7
kH = $c8
kI = $c9
kJ = $ca
kL = $cc
kM = $cd
kN = $ce
kO = $cf
kP = $d0
kQ = $d1
kR = $d2
kS = $d3
kT = $d4
kW = $d7
kX = $d8
kY = $d9
kZ = $da

;---------------------------------------------------------------- layout
RECLEN   = 254          ; REL record length
LINEMAX  = 252          ; max bytes in one line (record = flags,len,data)
F_NOCR   = $01          ; line flag: no CR follows this line in the file
MAXSL    = 32           ; most record cache slots (area CREG-$65ff)
REUREG   = $df00        ; REU controller (REC 8726)
IDLEJ    = 120          ; disk work in the background after 2 s without keys
DFJIF    = 5*60*60      ; free blocks are read again every 5 minutes
LBUF     = $6600        ; current line (record image)
TMPBUF   = $6700        ; raw record buffer
TMP2     = $6800        ; work line buffer
UNDOL    = $6900        ; undo record list
UNDOMAX  = 512          ; $6900-$6cff
FREESTK  = $6d00        ; free record stack
FREERECS = 8
FREEMAX  = FREERECS*127 ; 1016 entries, $6d00-$74ef
IDX      = $7500        ; line index, 2 bytes per line, up to $cfff
IDXRECS  = ($d000-IDX)/254
MAXLINES = IDXRECS*127
IDXEND   = IDX+IDXRECS*254  ; $cf4a: end of the last index record
PGBYTES  = (IDXRECS+7)/8  ; dirty bits, one per index record
YBUF     = $e000        ; yank register in the RAM under the KERNAL ROM
YBSIZE   = $1800        ; $e000-$f7ff (read with the ROM banked out)

; REL file record map
REC_HDR   = 1
REC_IDX0  = 2
REC_FREE0 = REC_IDX0+IDXRECS
REC_LINE0 = REC_FREE0+FREERECS

; header record fields
H_MAGIC  = 0
H_VER    = 4
H_IDXR   = 5
H_FREER  = 6
H_NLINES = 7
H_HWM    = 9
H_FREEC  = 11
H_CLEAN  = 13
H_MOD    = 14
H_CURL   = 15
H_CURC   = 17
H_TOPL   = 18
H_LEFT   = 20
H_NLEN   = 21
H_NAME   = 22
H_END    = 38
VERSION  = 1

LF_REL  = 2             ; logical file = secondary address
LF_SEQ  = 3
LF_CMD  = 15
LF_DIR  = 4             ; directory, for the free block count (sa 0)

; motion types
MT_LINE  = $01
MT_INCL  = $02
MT_KEEPW = $04
MT_EOL   = $08

; modes
M_NORMAL  = 0
M_INSERT  = 1
M_REPLACE = 2

CMDMAX  = 78
RECMAX  = 100           ; keys recorded for '.'
KQMAX   = 250
INSMAX  = 120

;---------------------------------------------------------------- zero page
; $02-$8f are saved on entry and restored on exit
ptr1     = $02
ptr2     = $04
ptr3     = $06
ptr4     = $08
mvsrc    = $0a
mvdst    = $0c
mvlen    = $0e
n1       = $10
n2       = $12
n3       = $14
rec      = $16
cptr     = $18
mptr     = $1a
ppt      = $1c
t0       = $1e
t1       = $1f
t2       = $20
t3       = $21
t4       = $22
t5       = $23
t6       = $24
t7       = $25
curline  = $26
topline  = $28
nlines   = $2a
lbline   = $2c
mline    = $2e
count    = $30
hwm      = $32
freecnt  = $34
idxdirty = $36
uline    = $38
uold     = $3a
unew     = $3c
unl0     = $3e
ucl      = $40
cnt1     = $42
l0       = $44
l1       = $46
pline    = $48
yl       = $4a
cl       = $4c
swk      = $4e
cb_a     = $50
cb_n     = $52
curcol   = $54
leftcol  = $55
wantcol  = $56
mcol     = $57
mode     = $58
lbvalid  = $59
lbdirty  = $5a
rdfrom   = $5b
rdcur    = $5c
uvalid   = $5d
uundone  = $5e
mtype    = $5f
opmode   = $60
hascount = $61
wlen     = $62
msglen   = $63
modified = $64
diskclean= $65
needsync = $66
didchange= $67
recording= $68
ucc      = $69
newhigh  = $6a
cnt8     = $6b
cs       = $6c
ce       = $6d
pcol     = $6e
plen     = $6f
crossed  = $70
bigword  = $71
wcls     = $72
opkey    = $73
cmdkey   = $74
noruler  = $75
srchtmp  = $77

;---------------------------------------------------------------- BASIC stub
* = $0801
        !word stubend, 2026
        !byte $9e
        !pet "2061"
        !byte 0
stubend !word 0

;======================================================================
; entry / exit
;======================================================================
!zone start
start   ldx #2
.zs     lda $00,x
        sta zpsave,x
        inx
        cpx #$90
        bne .zs
        cld
        lda #0                  ; clear zero page work area and variables
        ldx #2
.zc     sta $00,x
        inx
        cpx #$90
        bne .zc
        lda #<bss_start         ; (only up to bss_end: the REU block
        sta mvdst               ; follows it)
        lda #>bss_start
        sta mvdst+1
        lda #<(bss_end-bss_start)
        sta mvlen
        lda #>(bss_end-bss_start)
        sta mvlen+1
        jsr mem_zero
        tsx                     ; (nothing pushed since entry)
        stx savesp
        lda #<nmi_rti           ; RAM vectors under the KERNAL (used
        sta $fffa               ; while it is banked out for YBUF)
        sta $fffe
        lda #>nmi_rti
        sta $fffb
        sta $ffff
        lda $01
        sta save01
        lda VICMEM
        sta saved018
        lda RPTFLAG
        sta saverpt
        sei
        lda NMIVEC
        sta savenmi
        lda NMIVEC+1
        sta savenmi+1
        lda #<nmi_rti
        sta NMIVEC
        lda #>nmi_rti
        sta NMIVEC+1
        cli
        lda #$80                ; key repeat for all keys
        sta RPTFLAG
        lda #$36                ; BASIC ROM out, KERNAL + I/O in
        sta $01
        jsr init_tables
        jsr reu_setup
        lda LASTDEV
        cmp #8
        bcs +
        lda #8
+       sta dev
        lda #0
        sta files_open
        sta kqlen
        sta kqpos
        sta recording
        sta dotlen
        sta srchlen
        sta ytype
        sta havefile
        sta msglen
        sta noruler
        sta needsync
        sta pushback
        sta lastfch
        jsr scr_init
        jmp startup

nmi_rti rti                     ; RESTORE is ignored while editing

; leave to BASIC: close files, restore machine state
!zone exit_basic
exit_basic
        jsr close_all
        lda #$93
        jsr CHROUT
        lda saved018
        sta VICMEM
        lda saverpt
        sta RPTFLAG
        sei
        lda savenmi
        sta NMIVEC
        lda savenmi+1
        sta NMIVEC+1
        cli
        lda save01
        sta $01
        ldx #2
.zr     lda zpsave,x
        sta $00,x
        inx
        cpx #$90
        bne .zr
        ldx savesp
        txs
        rts

;======================================================================
; tables
;======================================================================
!zone init_tables
init_tables
        lda #<SCREEN
        sta t0
        lda #>SCREEN
        sta t1
        ldx #0
.r      lda t0
        sta rowlo,x
        lda t1
        sta rowhi,x
        clc
        lda t0
        adc #40
        sta t0
        bcc +
        inc t1
+       inx
        cpx #25
        bne .r
        rts

; PETSCII -> screen code; control codes show as reversed characters
; (X and Y are preserved)
!zone pet2scr
pet2scr cmp #$20
        bcc .ctl
        cmp #$40
        bcc .x
        cmp #$60
        bcc .s40
        cmp #$80
        bcc .s20
        cmp #$a0
        bcc .a40
        cmp #$c0
        bcc .s40
        cmp #$ff
        bcc .s80
        lda #$5e
.x      rts
.ctl    ora #$80
        rts
.s40    sec
        sbc #$40
        rts
.s20    sec
        sbc #$20
        rts
.a40    clc
        adc #$40
        rts
.s80    sec
        sbc #$80
        rts

;======================================================================
; screen
;======================================================================
!zone scr_init
scr_init
        lda #$0e                ; lower/upper case set
        jsr CHROUT
        lda #$93
        jsr CHROUT
        lda COLOR
        ldx #0
.c      sta COLRAM,x
        sta COLRAM+$100,x
        sta COLRAM+$200,x
        sta COLRAM+$2e8,x
        inx
        bne .c
        rts

; draw screen row X (0..TROWS-1)
!zone draw_row
draw_row
        lda rowlo+1,x
        sta ptr3
        lda rowhi+1,x
        sta ptr3+1
        txa
        clc
        adc topline
        sta n1
        lda topline+1
        adc #0
        sta n1+1
        lda n1
        cmp nlines
        lda n1+1
        sbc nlines+1
        bcs .tilde
        jsr line_ptr
        ldy #1
        lda (ptr1),y
        sec
        sbc leftcol
        bcs +
        lda #0
+       cmp #40
        bcc +
        lda #40
+       sta t2
        lda leftcol
        clc
        adc #2
        adc ptr1
        sta ptr2
        lda ptr1+1
        adc #0
        sta ptr2+1
        ldy #0
.ch     cpy t2
        beq .pad
        lda (ptr2),y
        jsr pet2scr
        sta (ptr3),y
        iny
        bne .ch
.tilde  ldy #0
        lda #TILDE
        sta (ptr3),y
        iny
.pad    lda #$20
.pl     cpy #40
        beq .x
        sta (ptr3),y
        iny
        bne .pl
.x      rts

; draw rows rdfrom..TROWS-1
!zone draw_rows
draw_rows
        ldx rdfrom
.l      cpx #TROWS
        bcs .x
        stx drow
        jsr draw_row
        ldx drow
        inx
        bne .l
.x      rts

; redraw whatever is pending, then the status line
!zone refresh
refresh lda rdfrom
        cmp #$ff
        beq .cur
        jsr draw_rows
        lda #$ff
        sta rdfrom
        lda #0
        sta rdcur
.cur    lda rdcur
        beq .st
        sec
        lda curline
        sbc topline
        tax
        jsr draw_row
        lda #0
        sta rdcur
.st     jsr draw_header
        jmp draw_status

; status line: message or mode, plus the ruler on the right
!zone draw_status
draw_status
        ldy #39
        lda #$20
.clr    sta STATLN,y
        dey
        bpl .clr
        ldy #0
        lda msglen
        beq .mode
.m      lda msgbuf,y
        jsr pet2scr
        sta STATLN,y
        iny
        cpy msglen
        bne .m
        cpy #26
        bcc .ruler
        rts
.mode   lda mode
        beq .ruler
        ldx #<m_insert
        ldy #>m_insert
        cmp #M_INSERT
        beq +
        ldx #<m_replace
        ldy #>m_replace
+       stx mptr
        sty mptr+1
        ldy #0
.mm     lda (mptr),y
        beq .ruler
        jsr pet2scr
        sta STATLN,y
        iny
        bne .mm
.ruler  sty lused                ; (width of the message or mode)
        lda noruler
        beq +
        rts
+
        ; build "line,col" in rulbuf
        clc
        lda curline
        adc #1
        sta n1
        lda curline+1
        adc #0
        sta n1+1
        jsr num2str
        ldx #0
.r1     lda numtxt,x
        sta rulbuf,x
        inx
        cpx numlen
        bne .r1
        lda #$2c
        sta rulbuf,x
        inx
        stx t3
        lda #0
        sta n1+1
        lda LBUF+1
        beq +
        ldy curcol
        iny
        tya
+       sta n1
        jsr num2str
        ldx t3
        ldy #0
.r2     lda numtxt,y
        sta rulbuf,x
        inx
        iny
        cpy numlen
        bne .r2
        stx t3                  ; ruler length
        lda #40
        sec
        sbc t3
        tay
        ldx #0
.r3     lda rulbuf,x
        sta STATLN,y
        iny
        inx
        cpx t3
        bne .r3
        ; markers left of the ruler: '+' modified, 'j' line has no CR
        lda #38
        sec
        sbc t3
        tay
        lda modified
        beq +
        lda #$2b
        sta STATLN,y
+       dey
        lda LBUF
        and #F_NOCR
        beq +
        lda #$0a                ; screen code 'j'
        sta STATLN,y
+       ; "N left": lines that can still be added before the line index is
        ; full, ending a blank before the markers, if the message leaves room
        sec
        lda #<MAXLINES
        sbc nlines
        sta n1
        lda #>MAXLINES
        sbc nlines+1
        sta n1+1
        jsr num2str
        lda #40-9               ; first column: 31 - ruler - digits
        sec
        sbc t3
        sec
        sbc numlen
        cmp lused
        beq .x
        bcc .x
        tay
        ldx #0
.c1     lda numtxt,x            ; (digits are their own screen codes)
        sta STATLN,y
        iny
        inx
        cpx numlen
        bne .c1
        ldx #0
.c2     lda s_left,x
        sta STATLN,y
        iny
        inx
        cpx #5
        bne .c2
.x      rts
s_left  !byte $20, $0c, $05, $06, $14   ; " left" in screen codes

; top row, reversed. Left: free blocks on the disk ("664 free") and
; the file name. Right: "reu n" (records waiting, with an REU) and
; "ram nn%", nn = share of the line index in use (lines / MAXLINES,
; rounded up): the index is the part of the RAM that grows with the file.
!zone draw_header
draw_header
        lda havefile
        bne +
        jmp .x
+
        jsr calc_pct
        ldy #39
        lda #$a0
.c      sta HDRLN,y
        dey
        bpl .c
        lda #0                  ; right side is built in hdrr
        sta hdrl
        lda reu_on
        beq .ram
        jsr reu_hdr_j           ; "reu n  ": records waiting
.ram    ldx #<s_ram
        ldy #>s_ram
        jsr hdr_str
        lda pctval
        sta n1
        lda #0
        sta n1+1
        jsr hdr_num
        lda #$25
        jsr hdr_chr
        lda #39                 ; right aligned, ends in column 38
        sec
        sbc hdrl
        tay
        dey                     ; the left side stops one column
        sty hlim                ; before it
        iny
        lda #40
        jsr hdr_out
        lda #0                  ; left side from column 1: "664 free  "
        sta hdrl                ; and the file name
        lda dfstate
        beq .name
        lsr
        bcc .q
        lda dfree
        sta n1
        lda dfree+1
        sta n1+1
        jsr hdr_num
        jmp .fr
.q      lda #$3f                ; '?': the last read failed
        jsr hdr_chr
.fr     ldx #<s_free
        ldy #>s_free
        jsr hdr_str
.name   ldy #0
.n      cpy fnlen
        beq +
        lda fname,y
        jsr hdr_chr
        iny
        bne .n
+       ldy #1
        lda hlim
        jmp hdr_out
.x      rts
; hdrr (hdrl characters) to the header row from column Y, up to
; column A (exclusive)
hdr_out sta hend
        ldx #0
.o      cpx hdrl
        beq .ox
        cpy hend
        bcs .ox
        lda hdrr,x
        jsr pet2scr
        ora #$80
        sta HDRLN,y
        iny
        inx
        bne .o
.ox     rts
hdr_chr ldx hdrl
        sta hdrr,x
        inc hdrl
        rts
hdr_str stx mptr
        sty mptr+1
        ldy #0
.hs     lda (mptr),y
        beq +
        jsr hdr_chr
        iny
        bne .hs
+       rts
hdr_num jsr num2str
        ldy #0
.hn     lda numtxt,y
        jsr hdr_chr
        iny
        cpy numlen
        bne .hn
        rts

; pctval = ceil(nlines*100 / MAXLINES), recomputed when nlines changes
!zone calc_pct
calc_pct
        lda nlines
        cmp pctl
        bne .c
        lda nlines+1
        cmp pctl+1
        beq .x
.c      lda nlines
        sta pctl
        lda nlines+1
        sta pctl+1
        lda #<(MAXLINES-1)
        sta acc
        lda #>(MAXLINES-1)
        sta acc+1
        lda #0
        sta acc+2
        ldx #100
.m      clc
        lda acc
        adc nlines
        sta acc
        lda acc+1
        adc nlines+1
        sta acc+1
        bcc +
        inc acc+2
+       dex
        bne .m
.d      sec
        lda acc
        sbc #<MAXLINES
        sta t3
        lda acc+1
        sbc #>MAXLINES
        sta t4
        lda acc+2
        sbc #0
        bcc .dn
        sta acc+2
        lda t4
        sta acc+1
        lda t3
        sta acc
        inx
        bne .d
.dn     stx pctval
.x      rts

; n1 -> numtxt/numlen (decimal), n1 destroyed
!zone num2str
num2str ldx #0
        ldy #0
        stx t4
.pw     lda #$30
        sta t5
.sub    lda n1
        sec
        sbc pow10lo,x
        sta t6
        lda n1+1
        sbc pow10hi,x
        bcc .dn
        sta n1+1
        lda t6
        sta n1
        inc t5
        bne .sub
.dn     lda t5
        cmp #$30
        bne .em
        lda t4
        beq .sk
.em     lda t5
        sta numtxt,y
        iny
        sta t4
.sk     inx
        cpx #4
        bne .pw
        lda n1
        ora #$30
        sta numtxt,y
        iny
        sty numlen
        rts
pow10lo !byte <10000, <1000, <100, <10
pow10hi !byte >10000, >1000, >100, >10

; print zero terminated PETSCII string X/Y at screen row t0, col t1
!zone print_at
print_at
        stx mptr
        sty mptr+1
        ldx t0
        clc
        lda rowlo,x
        adc t1
        sta ptr3
        lda rowhi,x
        adc #0
        sta ptr3+1
        ldy #0
.l      lda (mptr),y
        beq .x
        jsr pet2scr
        sta (ptr3),y
        iny
        bne .l
.x      rts

; cursor pointer for the text cursor
!zone text_cursor
text_cursor
        sec
        lda curline
        sbc topline
        tax
        lda curcol
        sec
        sbc leftcol
        clc
        adc rowlo+1,x
        sta cptr
        lda rowhi+1,x
        adc #0
        sta cptr+1
        rts

;======================================================================
; messages (status line)
;======================================================================
; msg_set: replace message with string X/Y; msg_add: append
!zone msg
msg_set lda #0
        sta msglen
msg_add stx mptr
        sty mptr+1
        ldy #0
.l      lda (mptr),y
        beq .x
        ldx msglen
        cpx #40
        bcs .x
        sta msgbuf,x
        inc msglen
        iny
        bne .l
.x      rts

msg_num jsr num2str             ; append decimal n1
        ldy #0
.n      cpy numlen
        beq .x
        lda numtxt,y
        jsr msg_chr
        iny
        bne .n

msg_chr ldx msglen              ; append char A
        cpx #40
        bcs +
        sta msgbuf,x
        inc msglen
+       rts

; append the file name in quotes
msg_fname
        lda #$22
        jsr msg_chr
        ldy #0
.f      cpy fnlen
        beq +
        lda fname,y
        jsr msg_chr
        iny
        bne .f
+       lda #$22
        jmp msg_chr

; show message X/Y immediately (no ruler) - used for progress
!zone msg_now
msg_now jsr msg_set
msg_show
        lda #1
        sta noruler
        jsr draw_status
        lda #0
        sta noruler
        rts

; show the drive error text as message
!zone msg_err
msg_err lda #0
        sta msglen
        ldy #0
.l      cpy errlen
        beq .x
        lda errbuf,y
        jsr msg_chr
        iny
        bne .l
.x      rts

;======================================================================
; keyboard
;======================================================================
; getkey: next key from the replay queue or the keyboard (blinking
; cursor at cptr).  Keys are recorded for '.' while recording is on.
!zone getkey
getkey  lda pushback
        beq +
        ldx #0
        stx pushback
        jmp .rec
+       ldx kqpos
        cpx kqlen
        bcc .queued
        lda #0
        sta kqpos
        sta kqlen
        sta idleok
        lda JIFFY
        sta lastkey
        ldy #0
        lda (cptr),y
        sta curunder
.lp     lda JIFFY
        and #$10
        beq .off
        lda curunder
        eor #$80
        jmp .st
.off    lda curunder
.st     ldy #0
        sta (cptr),y
        jsr GETIN
        cmp #0
        bne .got
        lda idleok              ; background work once the user pauses
        bne .idle
        lda JIFFY
        sec
        sbc lastkey
        cmp #IDLEJ
        bcc .lp
        lda #1
        sta idleok
.idle   lda NDX                 ; never with a key waiting
        bne .lp
        jsr df_idle             ; free blocks, every 5 minutes
        lda reu_on              ; REU: write behind, one record
        beq .lp
        lda NDX                 ; (a key may have come during df_idle)
        bne .lp
        jsr reu_idle_j
        jmp .lp
.got
        sta t7
        lda curunder
        ldy #0
        sta (cptr),y
        lda t7
        jmp .rec
.queued lda kqbuf,x
        inc kqpos
.rec    ldx recording
        beq .x
        ldx reclen
        cpx #RECMAX
        bcs .x
        sta recbuf,x
        inc reclen
.x      rts

; append A to the replay queue
!zone kq_add
kq_add  ldx kqpos
        cpx kqlen
        bcc +
        ldx #0
        stx kqpos
        stx kqlen
+       ldx kqlen
        cpx #KQMAX
        bcs +
        sta kqbuf,x
        inc kqlen
+       rts

; get a literal character: ^V then a key, or ^V ddd (decimal),
; or ^V x hh (hex).  Returns A.
!zone get_literal
get_literal
        jsr getkey
        cmp #kx
        beq .hex
        jsr is_digit
        bcc .x
        sec
        sbc #$30
        sta litv
        lda #1
        sta litn
.dl     jsr getkey
        jsr is_digit
        bcc .push
        sec
        sbc #$30
        sta t3
        lda litv                ; litv*10 + digit (wraps above 255)
        asl
        sta t4
        asl
        asl
        clc
        adc t4
        adc t3
        sta litv
        inc litn
        lda litn
        cmp #3
        bcc .dl
        lda litv
        rts
.push   sta pushback
        lda litv
.x      rts
.hex    lda #0
        sta litv
        sta litn
.hl     jsr getkey
        jsr hexval
        bcs .hpush
        sta t3
        lda litv
        asl
        asl
        asl
        asl
        ora t3
        sta litv
        inc litn
        lda litn
        cmp #2
        bcc .hl
        lda litv
        rts
.hpush  sta pushback
        lda litv
        rts

; C=1 if A is a digit
!zone is_digit
is_digit
        cmp #$30
        bcc .no
        cmp #$3a
        bcs .no
        sec
        rts
.no     clc
        rts

; hex digit A -> value, C=0 ok / C=1 not hex (A unchanged)
!zone hexval
hexval  cmp #$30
        bcc .no
        cmp #$3a
        bcc .d
        cmp #ka
        bcc .no
        cmp #kf+1
        bcs .no
        sec
        sbc #ka-10
        clc
        rts
.d      sec
        sbc #$30
        clc
        rts
.no     sec
        rts
