	.include doscall.mac
	.include iocscall.mac
	.include vector.mac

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
	pea	remove_string(pc)
	DOS	_PRINT
	addq.l	#4,sp
	bsr	remove
	move.l	#'PCM8',d0
	rte
remove_string:
	dc.b	'PCM8++ for Midiori is no longer resident',CRLF,0

	.even
	; TODO: everyone seems to do this, but it's a giant use-after-free???
remove:
	IRQOFF
	move.w	#$00FF,($ECC100)
	move.l	(old_irq4),(LEVEL4_VEC*4).w
	move.w	#0,($ECC184)
	IRQON
	lea	(TRAP2_VEC*4).w,a1
	move.l	(a1),a0
	move.l	(old_trap2),(a1)
	pea	(text_start-$F0)(pc)
	DOS	_MFREE
	addq.l	#4,sp
	rts

irq4_handler:
	tst.w	($ECC106)
	rte
ssp:
	ds.l	1
old_trap2:
	ds.l	1
old_irq4:
	ds.l	1
resident_end:

entry:
	lea.l	(stack_start),sp
	; TODO: clear BSS
	pea	startup_msg(pc)
	DOS	_PRINT
	addq.l	#4,sp
	; check args
	moveq.l	#0,d0
	move.b	(a2)+,d0
	bsr	parse_args
	; scan for existing installation
	sub.l	a1,a1
	IOCS	_B_SUPER
	move.l	d0,ssp
	addq.l	#6,sp
	bsr	check_install
	bne	pcm8_present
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
pcm8_present:
	; is the driver we found our own?
	bmi	install_err
	; we are already present
	bra	done
install_err:
	pea	another_driver_msg(pc)
	DOS	_PRINT
done:
	trap	#$2
	DOS	_EXIT
startup_msg:
	dc.b	'PCM8++ for Midiori',CRLF,0
another_driver_msg:
	dc.b	'Another PCM8 is already loaded.',CRLF,0
install_msg:
	dc.b	'Driver is now resident.',CRLF,0

	.even

parse_args:
	tst.b	d0
	beq	parse_done
parse_done:
	rts

	; d0 < 0 cannot install (N set)
	; d0 == 0: installable (Z set)
	; d0 > 0: already installed (Z clear, N clear)
check_install:
	; check if any PCM8 is already present
	move.l	(TRAP2_VEC*4).w,a0
	subq.l	#8,a0
	; all PCM4/8 magic numbers end in '/'
	cmpi.b	#'/',4(a0)
	bne	2f
	; PCM4 can never be our driver
	cmpi.l	#'PCM4',(a0)
	beq	1f
	; PCM8 might be our driver
	cmpi.l	#'PCM8',(a0)
	bne	2f
	; PCM8 is present, see if it's ours
	subq.l	#8,a0
	cmpi.l	#'PCM8',(a0)
	bne	1f
	cmpi.w	#'MD',4(a0)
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
	move.w	#1,($ECC184)
	move.w	#$00FF,($ECC100)
	IRQON
	rts

	.bss
	.even

	ds.l	$400
stack_start:
	.end	entry
