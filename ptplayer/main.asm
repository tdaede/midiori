MINIMAL equ 1
NO_TIMERS equ 1

CARD_BASE equ $ECC000

; for watching writes in emulator
;CARD_BASE equ $200000

OPM_STAT equ $E90003

CRLF	reg	$0D,$0A


	.global _start
_start:
	lea	stack_base,sp
	; clear BSS
	lea	(sbss),a0
	move.l	#ebss,d0
	sub.l	a0,d0
	lsr.l	#2,d0
	moveq.l	#0,d1
bssloop:
	move.l	d1,(a0)+
	dbra	d0,bssloop
	sub.l	#$10000,d0
	cmp.l	#-1,d0
	bne.s	bssloop
	; print load address
	lea.l	_start(pc),a0
	move.l	a0,d1
	bsr	hexlongwordlf
	; load file
	move.l	a2,a0
	jsr	load_file
	cmp.l	#0,a0
	beq	exit
	; enter supervisor mode
	pea	$0.w
	dc.w	$FF20
	move.l	d0,(sp)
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
	; Ensure mercury DMA requests are stopped
	move.w	d0,$184(a6)	; mercury mode
	move.b	d0,$90(a6)	; disable EXREQ
	move.w	#1,$184(a6)	; pcm8 mode
	; disable all channels
	move.w	#$00FF,$100(a6)
	; clear volume
	move.l	d0,$12(a6)
	move.l	d0,$32(a6)
	move.l	d0,$52(a6)
	move.l	d0,$72(a6)
	; set format to 8-bit signed PCM
	move.w	d0,$16(a6)
	move.w	d0,$36(a6)
	move.w	d0,$56(a6)
	move.w	d0,$76(a6)
	; IOCS _OPMINTST(timer_handler)
	lea	timer_handler(pc),a1
	moveq.l	#$6a,d0
	trap	#$F
	tst.l	d0
	bne	done ; installation failed
	; IOCS _B_INTVCS($1C, card_handler)
	moveq.l	#$1C,d1
	lea	card_handler(pc),a1
	moveq.l	#$80,d0
	trap	#$F
	move.l	d0,old_int4
	; load MOD
	lea	modfile,a0
	moveq.l	#0,d0
	move.l	d0,a1
	jsr	_mt_init
	; setup display
	jsr	clear_screen
	jsr	print_samples
	jsr	print_title
	; IOCS _B_CUROFF()
	moveq.l	#$1F,d0
	trap	#$F
	; configure+enable OPM timer
	moveq.l	#$b2,d0
	jsr	set_opm_timerb
	jsr	ena_opm_timerb
1:	btst.b	#4,$e88001 ; wait vbl
	beq.s	1b
	jsr	display
2:	btst.b	#4,$e88001 ; wait vbl
	bne.s	2b
	; IOCS	_BITSNS()
	moveq.l	#0,d1
	moveq.l	#$4,d0
	trap	#$F
	btst	#1,d0
	beq.s	1b
	; player done
	; disable all channels
	move.w	#$00FF,$100(a6)
	; disable OPM timer
	jsr	dis_opm_timerb
	; IOCS _OPMINTST($1C, old_int4)
	moveq.l	#$1C,d1
	move.l	old_int4,a1
	moveq.l	#$80,d0
	trap	#$F
	; IOCS _OPMINTST(NULL)
	moveq.l	#0,d1
	move.l	d1,a1
	moveq.l	#$6a,d0
	trap	#$F
	; print an extra newline
	lea	crlf(pc),a1
	moveq.l	#$21,d0
	trap	#$F
done:
	lea	CARD_BASE,a6
	move.w	#$00FF,$100(a6) ; disable all channels
	move.w	#0,$184(a6)	; mercury mode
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
	; IOCS _B_CURON()
	moveq.l	#$1E,d0
	trap	#$F
	; leave supervisor mode
	; old SSP is already at current SP
	dc.w	$FF20
	move.w	#$00FF,-(sp)
	move.w	#$6,-(sp)
	dc.w	$FF0C ; DOS _KFLUSH
exit:
	; DOS _EXIT
	dc.w	$FF00

opm_wait:
1:	tst.b	(a0)
	bmi.s	1b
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
	move.b	#0b00111010,(a0)
	rts

dis_opm_timerb:
	lea	OPM_STAT,a0
	bsr.s	opm_wait
	; reset+disable timers
	move.b	#$14,-2(a0)
	bsr.s	opm_wait
	move.b	#0b00110000,(a0)
	rts

timer_handler:
	movem.l	d0-d7/a0-a6,-(sp)
	bsr.s	ena_opm_timerb
	lea	CARD_BASE,a6
	jsr	_mt_music
	jsr	_mt_dmaon
	;jsr	_mt_setrep
	movem.l	(sp)+,d0-d7/a0-a6
	rte

card_handler:
	movem.l	d0-d7/a0-a6,-(sp)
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
1:	jmp	1b

addr_handler:
	ori.w	#$0700,sr
	lea	addr_msg(pc),a1
	moveq.l	#$21,d0
	trap	#$F
	bra.s	print_frame

hexword:
	moveq.l	#3,d7
	lea	chartab(pc),a0
	lea	(msgbuf+4)(pc),a1
	move.b	#0,(a1)
1:
	move.b	d1,d2
	lsr.w	#4,d1
	and.w	#$F,d2
	move.b	(a0,d2.w),-(a1)
	dbf	d7,1b
	moveq.l	#$21,d0
	trap	#$F
	rts

hexwordlf:
	bsr.s	hexword
	lea	crlf(pc),a1
	moveq.l	#$21,d0
	trap	#$F
	rts

hexlongword:
	swap	d1
	bsr.s	hexword
	swap	d1
	bra.s	hexword

hexlongwordlf:
	swap	d1
	bsr.s	hexword
	swap	d1
	bra.s	hexwordlf

load_file:
	moveq.l	#0,d7
	move.l	d7,a1
	move.b	(a0)+,d7
	beq.s	file_done
	; a0 now points at filename
	; DOS _OPEN(a0, O_READONLY)
	move.w	#0,-(sp)
	pea	(a0)
	dc.w	$ff3D
	addq.l	#6,sp
	tst.l	d0
	bmi.s	file_done
	move.w	d0,d1
	; get file size
	move.w	#2,-(sp) ; SEEK_END
	move.l	#0,-(sp) ; OFFSET
	move.w	d0,-(sp) ; FILENO
	dc.w	$FF42	; DOS _SEEK
	cmp.l	#$80000,d0
	bhs.s	file_close
	move.l	d0,d2	; size
	move.w	#0,6(sp) ; SEEK_SET
	dc.w	$FF42	; DOS _SEEK
	addq.l	#8,sp
	lea	(modfile),a1
	move.l	d2,-(sp)  ; LEN
	move.l	a1,-(sp)  ; BUFFER
	move.w	d1,-(sp)  ; FILENO
	dc.w	$FF3F	  ; DOS _READ
	lea	(10,sp),sp
file_close:
	move.w	d1,-(sp) ; FILENO
	dc.w	$FF3E	 ; DOS _CLOSE
	addq.l	#2,sp
file_done:
	move.l	a1,a0
	rts

display:
	; locate cursor to correct position on last line
;	moveq.l	#60,d1
;	moveq.l	#30,d2
;	moveq.l	#$23,d0
;	trap	#$F
	lea	mt_data,a0
	moveq.l	#0,d0
	moveq.l	#0,d1
	move.w	sr,d7
	ori.w	#$2700,sr
	move.b	mt_SongPos(a0),d0 ; order
	move.w	mt_PatternPos(a0),d2 ; row*16
	move.w	d7,sr
	move.l	mt_mod(a0),a0
	lea	952(a0),a1
	move.b	(a1,d0.w),d1 ; pattern
	lsr.w	#4,d2 ; row
	jsr	vis_update
	; TODO: why do I keep having to do this???
	; IOCS _B_CUROFF()
	moveq.l	#$1F,d0
	trap	#$F
;	move.w	d2,-(sp)
;	move.w	d1,-(sp)
;	move.w	d0,d1
;	bsr	hexword
;	moveq.l	#$20,d1
;	moveq.l	#$20,d0
;	trap	#$f
;	move.w	(sp)+,d1
;	bsr	hexword
;	moveq.l	#$20,d1
;	moveq.l	#$20,d0
;	trap	#$f
;	move.w	(sp)+,d1
;	bsr	hexword
	rts

prev_pat:
	dc.w	$FFFF
prev_row:
	dc.w	$FFFF

clear_screen:
	moveq.l	#2,d1
	moveq.l	#$2a,d0
	trap	#$F
	rts

print_title:
	; locate cursor to correct position on last line
	moveq.l	#24,d1
	moveq.l	#30,d2
	moveq.l	#$23,d0
	trap	#$F
	lea	mt_data,a1
	lea	msgbuf(pc),a0
	move.l	mt_mod(a1),a1
	move.b	#$20,(a0)+
	moveq.l	#19,d0
1:	move.b	(a1)+,(a0)+
	dbeq	d0,1b
	bne.s	2f
	subq.l	#1,a0
2:	move.b	#$0D,(a0)+
	move.b	#$0A,(a0)+
	clr.b	(a0)
	lea	msgbuf(pc),a1
	moveq.l	#$21,d0
	trap	#$F
	rts

print_samples:
	moveq.l	#30,d1
	lea	mt_data,a2
	move.l	mt_mod(a2),a2
	lea	20(a2),a2
1:	lea	msgbuf(pc),a0
	move.l	a2,a1
	moveq.l	#21,d0
	move.b	#$0D,(a0)+
	move.b	#$0A,(a0)+
2:	move.b	(a1)+,(a0)+
	dbeq	d0,2b
	clr.b	(a0)
	lea	msgbuf(pc),a1
	moveq.l	#$21,d0
	trap	#$F
	lea	30(a2),a2
	dbra	d1,1b
	rts

msgbuf:
	.ds.b	128

chartab:
	.dc.b	'0123456789ABCDEF'
crlf:
	.dc.b	CRLF,0
berr_msg:
	.dc.b	'BUS ERROR',CRLF,0
addr_msg:
	.dc.b	'ADDRESS ERROR',CRLF,0

	.even

	.include vis.asm

	.include ptplayer_conv.asm

	.data
ftab:
	.include ftab.asm
ptab:
	.include ptab.asm

	.bss
sbss:
modfile:
	ds.w	$40000
old_int4:
	ds.l	1
stack_buf:
	ds.w	$1000
stack_base:
ebss:
