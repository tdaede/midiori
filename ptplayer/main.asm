MINIMAL = 1
NO_TIMERS = 1

CARD_BASE = $EAFA00

; for watching writes in emulator
; CARD_BASE = $200000

OPM_STAT = $E90003


_start:
	lea	stack_base,sp
	; enter supervisor mode
	pea	$0
	dc.w	$FF20
	move.l	d0,(sp)
	; print load address
	lea.l	_start(pc),a0
	move.l	a0,d1
	bsr	hexlongwordlf
	; bus error debug handler
	pea	(berr_handler)
	move.w	#$2,-(sp)
	dc.w	$FF25
	addq.l	#6,sp
	move.l	d0,-(sp)
	; address error debug handler
	pea	(addr_handler)
	move.w	#$3,-(sp)
	dc.w	$FF25
	addq.l	#6,sp
	move.l	d0,-(sp)
	lea	CARD_BASE,a6
	; stop the card
	move.w	#1,$104(a6)	; disable DMA
	moveq.l	#0,d0
	move.w	#$00FF,$100(a6) ; disable all channels
	move.w	d0,$04(a6)      ; clear length upper word
	move.w	d0,$24(a6)
	move.w	d0,$44(a6)
	move.w	d0,$64(a6)
	move.w	d0,$104(a6)	; enable DMA
	; clear volume
	move.w	d0,$12(a6)
	move.w	d0,$32(a6)
	move.w	d0,$52(a6)
	move.w	d0,$72(a6)
	; IOCS _OPMINTST(timer_handler)
	lea	timer_handler(pc),a1
	moveq.l	#$6a,d0
	trap	#$F
	tst.l	d0
	bne.s	done ; installation failed
	; load MOD
	lea	modfile,a0
	moveq.l	#0,d0
	move.l	d0,a1
	jsr	_mt_init
	; configure+enable OPM timer
	moveq.l	#$b2,d0
	jsr	set_opm_timerb
	jsr	ena_opm_timerb
	; IOCS	_BITSNS()
.1:	moveq.l	#0,d1
	moveq.l	#$4,d0
	trap	#$F
	btst	#1,d0
	beq.s	.1
	; disable OPM timer
	jsr	dis_opm_timerb
	; IOCS _OPMINTST(NULL)
	moveq.l	#0,d1
	move.l	d1,a1
	moveq.l	#$6a,d0
	trap	#$F
done:
	lea	CARD_BASE,a6
	move.w	#$00FF,$100(a6) ; disable all channels
	; restore address error handler
	move.l	(sp)+,d0
	move.w	#$3,-(sp)
	move.l	d0,-(sp)
	dc.w	$FF25
	addq.l	#6,sp
	; restore berr handler
	move.l	(sp)+,d0
	move.w	#$2,-(sp)
	move.l	d0,-(sp)
	dc.w	$FF25
	addq.l	#6,sp
	; leave supervisor mode
	dc.w	$FF20
	; DOS _EXIT
	dc.w	$FF00

opm_wait:
.1:	tst.b	(a0)
	bmi.s	.1
	rts

set_opm_timerb:
	lea	OPM_STAT,a0
	bsr.s	opm_wait
	move.b	#$12,-2(a0)
	bsr.s	opm_wait
	move.b	d0,(a0)
	rts

	; also works as ACK
ena_opm_timerb:
	lea	OPM_STAT,a0
	bsr.s	opm_wait
	; reset both, but only load+en B
	move.b	#$14,-2(a0)
	bsr.s	opm_wait
	move.b	#%00111010,(a0)
	rts

dis_opm_timerb:
	lea	OPM_STAT,a0
	bsr.s	opm_wait
	; reset+disable timers
	move.b	#$14,-2(a0)
	bsr.s	opm_wait
	move.b	#%00110000,(a0)

	rts

timer_handler:
	movem.l	d0-d7/a0-a6,-(sp)
	bsr.s	ena_opm_timerb
	lea	CARD_BASE,a6
	jsr	_mt_music
	jsr	_mt_dmaon
	jsr	_mt_setrep
	movem.l	(sp)+,d0-d7/a0-a6
	rte

berr_handler:
	ori.w	#$0700,sr
	lea	berr_msg(pc),a1
	moveq.l	#$21,d0
	trap	#$F
print_frame:
	move.w	(sp)+,d1	; access attributes
	bsr.s	hexwordlf
	move.l	(sp)+,d1	; access address
	bsr.s	hexlongwordlf
	move.w	(sp)+,d1	; IR
	bsr.s	hexwordlf
	move.w	(sp)+,d1	; SR
	bsr.s	hexwordlf
	move.l	(sp)+,d1	; PC
	bsr.s	hexlongwordlf
.1:	jmp	.1

addr_handler:
	ori.w	#$0700,sr
	lea	addr_msg(pc),a1
	moveq.l	#$21,d0
	trap	#$F
	bra.s	print_frame

hexword:
	moveq.l	#3,d7
	lea	chartab(pc),a0
	lea	(errbuf+4)(pc),a1
	move.b	#0,(a1)
.1:
	move.b	d1,d2
	lsr.w	#4,d1
	and.w	#$F,d2
	move.b	(a0,d2),-(a1)
	dbf	d7,.1
	moveq.l	#$21,d0
	trap	#$F
	rts

hexwordlf:
	bsr.s	hexword
	lea	crlf(pc),a1
	moveq.l	#$21,d0
	trap	#$F
	rts

hexlongwordlf:
	swap	d1
	bsr.s	hexword
	swap	d1
	jmp	hexwordlf

errbuf:
	ds.b	5

chartab:
	dc.b	"0123456789ABCDEF"
crlf:
	dc.b	"\r\n\0"
berr_msg:
	dc.b	"BUS ERROR\r\n\0"
addr_msg:
	dc.b	"ADDRESS ERROR\r\n\0"

	even

	include	ptplayer.asm

	data
ftab:
	include	ftab.asm
ptab:
	include ptab.asm
modfile:
	incbin	SHADOWRU.MOD
stack_buf:
	ds.w	$1000
stack_base:
