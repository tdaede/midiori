	.include doscall.mac
	.include iocscall.mac
	.include vector.mac
	.include midiori.inc
	.include pcm8pp.inc

CRLF	reg	$0D,$0A

IRQOFF	.macro
	ori.w	#$0700,sr
	.endm
IRQON	.macro
	andi.w	#$F8FF,sr
	.endm

	.text
text_start:
	; PCM8++ ID string
	dc.b	'PCM8MD00'
	; PCM8 detection string
	dc.b	'PCM8/xxx'
trap2_handler:
	movem.l	d1-d7/a0-a6,-(sp)
	move.w	d0,d6
	cmp.w	#$0100,d0
	bhs	hicmd
	and.w	#$00F0,d0
	; TODO: other playback commands
	bne	trap2_err
	; standard note playback command
	and.w	#$000F,d6
	cmp.w	#$0008,d6
	bge	trap2_err
	lea	(MIDIORI_CTRL),a2
	lea	(MIDIORI_CHAN),a3
	lea	PCM8_CHANS(pc),a4
	; if it's a length query, don't stop audio
	tst.l	d2
	; TODO: implement length query
	bmi	trap2_err
	; create a channel bitmask
	moveq.l	#1,d0
	lsl.w	d6,d0
	; HACK FOR DEBUG (or leave this in?)
	and.b	chan_mask(pc),d0
	beq	chan_done
	; stop the channel
	move.w	d0,CTRL_STOP(a2)
	; if length was 0, we're done
	tst.l	d2
	beq	chan_done
	; convert channel count to register bank offset
	move.w	d6,d5
	lsl.w	#CHAN_REGS_SHIFT,d6
	lea	(a3,d6.w),a3
	; get channel data pointer
	add.w	d5,d5
	add.w	d5,d5
	lea	(a4,d5.w),a4
	; update channel state
	move.l	a1,CHAN_PTR(a3)
	move.l	d2,CHAN_LEN(a3)
	; check if we're reading volume from old or new value
	move.w	d1,d2
	swap	d1
	tst.b	d1
	bpl	1f
	; if panning didn't change either, skip
	tst.b	d2
	bmi	skip_vol
	; get volume and mask with panning per-channel
	; TODO: volume is only applied for ADPCM samples. Otherwise, just pan
	; TODO: panning is global, probably want regs for this
	move.b	PCM8_VOL(a4),d1
1:	move.b	d1,PCM8_VOL(a4)
	add.b	d1,d1
	and.w	#$001E,d1
	lea	vol_tbl(pc),a5
	move.w	(a5,d1.w),d1
	tst.b	d2
	bpl	1f
	move.b	PCM8_PAN(a4),d2
1:	move.b	d2,PCM8_PAN(a4)
	btst.l	#0,d2
	sne.b	d3
	ext.w	d3
	and.w	d1,d3
	move.w	d3,CHAN_VOLL(a3)
	btst.l	#1,d2
	sne.b	d3
	ext.w	d3
	and.w	d1,d3
	move.w	d3,CHAN_VOLR(a3)
skip_vol:
	lsr.w	#8,d2
	tst.b	d2
	bpl	1f
	move.b	PCM8_FORM(a4),d2
1:	move.b	d2,PCM8_FORM(a4)
	cmp.b	#5,d2
	blo	chan_adpcm
	beq	chan_16bit
	cmp.b	#6,d2
	; TODO: support more formats
	bne	chan_done
chan_8bit:
	; 8-bit PCM@15.625KHz
	; HACK!
	move.l	#$01000100,CHAN_VOLL(a3)
	move.w	#$0,CHAN_FORM(a3)
	move.w	#$5354,CHAN_STEP(a3)
	bra	chan_start
chan_16bit:
	; 16-bit PCM@15.625KHz
	; HACK!
	move.l	#$01000100,CHAN_VOLL(a3)
	move.w	#$1,CHAN_FORM(a3)
	move.w	#$5354,CHAN_STEP(a3)
	bra	chan_start
chan_adpcm:
	move.w	#$3,CHAN_FORM(a3)
	add.w	d2,d2
	move.w	adpcm_step_tbl(pc, d2.w),CHAN_STEP(a3)
chan_start:
	; start playback
	move.w	d0,CTRL_START(a2)
chan_done:
	moveq.l	#$0,d0
trap2_exit:
	movem.l	(sp)+,d1-d7/a0-a6
	rte
	; TODO: I think this is actually logarithmic
vol_tbl:
	dc.w    $000
	dc.w    $011
	dc.w    $022
	dc.w    $033
	dc.w    $044
	dc.w    $055
	dc.w    $066
	dc.w    $077
	dc.w    $089
	dc.w    $09A
	dc.w    $0AB
	dc.w    $0BC
	dc.w    $0CD
	dc.w    $0DE
	dc.w    $0EF
	dc.w    $100
adpcm_step_tbl:
	dc.w	$14D4 ;  3.9062KHz
	dc.w	$1BC6 ;	 5.2080KHz
	dc.w	$29AA ;  7.8125KHz
	dc.w	$378D ; 10.4167KHz
	dc.w	$5354 ; 15.6250KHz

hicmd:	; anything >= $0100
	cmp.w	#-1,d0
	beq	trap2_remove
	cmp.w	#$0100,d0
	beq	trap2_stop
	cmp.w	#$0101,d0
	beq	trap2_pause
	cmp.w	#$01FE,d0
	beq	trap2_lock
	cmp.w	#$01FF,d0
	beq	trap2_unlock
trap2_err:
	moveq.l	#-1,d0
	bra	trap2_exit
trap2_unlock:
	tst.b	lock_flag
	seq.b	d0
	sf.b	lock_flag
	ext.w	d0
	ext.l	d0
	bra	trap2_exit
trap2_lock:
	tst.b	lock_flag
	sne.b	d0
	st.b	lock_flag
	ext.w	d0
	ext.l	d0
	bra	trap2_exit
trap2_remove:
	; cannot remove if locked
	tst.b	lock_flag
	bne	trap2_err
	bsr	remove
	moveq.l	#0,d0
	bra	trap2_exit
trap2_pause:
	; TODO: hardware cannot actually pause yet
trap2_stop:
	; stop all channels (also clears pending IRQs)
	move.w	#$00FF,(MIDIORI_CTRL+CTRL_STOP)
	moveq.l	#0,d0
	bra	trap2_exit

	; TODO: everyone seems to do this, but it's a giant use-after-free???
remove:
	IRQOFF
	move.w	#$00FF,(MIDIORI_CTRL+CTRL_STOP)
	move.l	(old_irq4),(LEVEL4_VEC*4).w
	IRQON
	; revert back to Mercury compatibility mode
	move.w	#0,(MIDIORI_META+META_PCMMODE)
	lea	(TRAP2_VEC*4).w,a1
	move.l	(a1),a0
	move.l	(old_trap2),(a1)
	pea	(text_start-$F0)(pc)
	DOS	_MFREE
	addq.l	#4,sp
	rts

irq4_handler:
	movem.l	d0-d2/a0-a1,-(sp)
	lea	(MIDIORI_BASE),a0
	lea	CTRL_REGS(a0),a1
	moveq.l	#0,d0
	moveq.l	#1,d1
	; TODO: would be nice to do without masking IRQs for this long
	IRQOFF
	; get pending mask, ACK IRQ
	move.w	CTRL_IACK(a1),d2
	bra	3f
1:	move.w	d1,CTRL_DMAINH(a1)
	; TODO: other modes
	; length 0 automatically stops the channel on loop
	move.l	d0,CHAN_LEN(a0)
	move.w	d0,CTRL_DMAINH(a1)
2:	lea	CHAN_REGS_SIZE(a0),a0
3:	lsr.w	#1,d2
	bcs	1b
	bne	2b
	movem.l	(sp)+,d0-d2/a0-a1
	rte

PCM8_CHANS:
chan0:	.dc.l	$00080403
chan1:	.dc.l	$00080403
chan2:	.dc.l	$00080403
chan3:	.dc.l	$00080403
chan4:	.dc.l	$00080403
chan5:	.dc.l	$00080403
chan6:	.dc.l	$00080403
chan7:	.dc.l	$00080403

old_trap2:
	dc.l	0
old_irq4:
	dc.l	0
lock_flag:
	dc.b	0
chan_mask:
	dc.b	$FF
resident_end:

	.even
entry:
	lea	(stack_start),sp
	; clear BSS
	moveq.l	#0,d0
	lea	bss_start(pc),a0
	move.l	#((bss_end-bss_start)/4),d1
	bra	2f
1:	move.l	d0,(a0)+
2:	dbra	d1,1b
	clr.w	d1
	subq.l	#1,d1
	bcc	1b
	pea	startup_msg(pc)
	DOS	_PRINT
	addq.l	#4,sp
	; check args
	move.l	a2,a0
	moveq.l	#0,d0
	move.b	(a0)+,d0
	bsr	parse_args
	beq	1f
3:	bsr	usage
	DOS	_EXIT
1:	tst.b	help_flag
	bne	3b
	; get installation status
	sub.l	a1,a1
	IOCS	_B_SUPER
	; TODO: should we return to user mode after this?
	bsr	check_install
	tst.b	remove_flag
	bne	attempt_remove
	; user wants installation, see if we can do it
	tst.l	d0
	bne	1f
	; driver not present, can install
	bsr	install
	pea	install_msg(pc)
	DOS	_PRINT
	lea	resident_end(pc),a0
	lea	text_start(pc),a1
	sub.l	a1,a0
	clr.w	-(sp)
	move.l	a0,-(sp)
	DOS	_KEEPPR
	; PCM8 already loaded, cannot install
1:	pea	already_resident_msg(pc)
	DOS	_PRINT
	addq.l	#4,sp
	DOS	_EXIT
attempt_remove:
	; can only remove if it is our own variant of the driver
	tst.l	d0
	bmi	4f
	beq	3f
	; tell TSR to remove itself
	moveq.l	#-1,d0
	trap	#$2
	tst.l	d0
	bmi	2f
	pea	remove_msg(pc)
1:	DOS	_PRINT
	addq.l	#4,sp
	DOS	_EXIT
2:	pea	remove_err_msg(pc)
	bra	1b
3:	pea	not_resident_msg(pc)
	bra	1b
4:	pea	other_driver_msg(pc)
	bra	1b

usage:
	pea	usage_msg(pc)
	DOS	_PRINT
	addq.l	#4,sp
	rts

usage_msg:
	dc.b	'TODO: Usage',CRLF,0
startup_msg:
	dc.b	'PCM8++ for Midiori',CRLF,0
already_resident_msg:
	dc.b	'Error: PCM8 is already resident.',CRLF,0
not_resident_msg:
	dc.b	'Error: PCM8 is not resident.',CRLF,0
install_msg:
	dc.b	'PCM8 is now resident.',CRLF,0
remove_msg:
	dc.b	'PCM8 was removed.',CRLF,0
remove_err_msg:
	dc.b	'Error: PCM8 could not be removed.',CRLF,0
other_driver_msg:
	dc.b	'Error: cannot remove other PCM8.',CRLF,0


	.even

parse_args:
	tst.b	d0
	beq	args_done
	cmp.b	#'-',(a0)
	beq	1f
	cmp.b	#'/',(a0)
	bne	args_err
1:	addq.l	#1,a0
	move.b	(a0)+,d1
	; convert to uppercase
	and.b	#$DF,d1
	cmp.b	#'R',d1
	beq	set_remove
	cmp.b	#'M',d1
	beq	set_mask
	cmp.b	#'H',d1
	bne	args_err
set_help:
	move.b	#1,help_flag
	bra	args_ok
set_mask:
	move.l	d0,d7
	bsr	parse_hexbyte
	bmi	args_err
2:	move.b	d0,chan_mask
	move.l	d7,d0
	bra	args_ok
set_remove:
	move.b	#1,remove_flag
args_ok:
	moveq.l	#0,d0
args_done:
	rts
args_err:
	moveq.l	#-1,d0
	rts

parse_hexbyte:
	move.w	#$F000,d0
	moveq.l	#1,d2
1:	move.b	(a0)+,d1
	beq	4f
	cmp.b	#' ',d1
	beq	4f
	cmp.b	#'0',d1
	blo	6f
	cmp.b	#'9',d1
	bhi	2f
	; argument is in [0,9]
	sub.b	#'0',d1
	bra	3f
	; force uppercase
2:	and.b	#$DF,d1
	cmp.b	#'A',d1
	blo	6f
	cmp.b	#'F',d1
	bhi	6f
	sub.b	#('A'-$A),d1
3:	lsl.w	#4,d0
	or.b	d1,d0
	dbf	d2,1b
	bra	5f
4:	subq.l	#1,a0
5:	tst.w	d0
	rts
6:	moveq.l	#-1,d0
	rts

	; d0 < 0 cannot install (N set)
	; d0 == 0: installable (Z set)
	; d0 > 0: already installed (Z clear, N clear)
check_install:
	; check if any PCM8 is already present
	move.l	(TRAP2_VEC*4).w,a0
	subq.l	#8,a0
	; all PCM4/8 magic numbers end in '/'
	cmp.b	#'/',4(a0)
	bne	2f
	; PCM4 can never be our driver
	cmp.l	#'PCM4',(a0)
	beq	1f
	; PCM8 might be our driver
	cmp.l	#'PCM8',(a0)
	bne	2f
	; PCM8 is present, see if it's ours
	subq.l	#8,a0
	cmp.l	#'PCM8',(a0)
	bne	1f
	cmp.w	#'MD',4(a0)
	bne	1f
	; our driver is installed
	moveq.l	#1,d0
	rts
	; a different PCM8 is installed
1:	moveq.l	#-1,d0
	rts
	; no PCM8 is installed
2:	moveq.l	#0,d0
	rts

install:
	lea	(TRAP2_VEC*4).w,a0
	move.l	(a0),old_trap2
	move.l	#trap2_handler,(a0)
	lea	(LEVEL4_VEC*4).w,a0
	IRQOFF
	move.l	(a0),old_irq4
	move.l	#irq4_handler,(a0)
	; ensure Mercury DMA is disabled
	moveq.l	#0,d0
	move.w	d0,(MIDIORI_META+META_PCMMODE)
	move.b	d0,($ECC090)
	; now we can enable native mode
	move.w	#1,(MIDIORI_META+META_PCMMODE)
	move.w	#$00FF,(MIDIORI_CTRL+CTRL_STOP)
	IRQON
	rts

	.bss
	.even
bss_start:
help_flag:
	ds.b	1
remove_flag:
	ds.b	1

	.align	4
bss_end:
	ds.l	$400
stack_start:
	.end	entry
