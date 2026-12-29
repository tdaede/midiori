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
	cmp.w	#-1,d0
	bne	1f
	bsr	remove
	moveq.l	#0,d0
trap2_exit:
	rte
1:	moveq.l	#-1,d0
	bra	trap2_exit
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
old_trap2:
	ds.l	1
old_irq4:
	ds.l	1
resident_end:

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
	; tell TSR to remove itself (API allows this to fail so we check)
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
	dc.b	'TODO',CRLF,0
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
	cmp.b	#'H',d1
	bne	args_err
set_help:
	move.b	#1,help_flag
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
	move.w	#1,($ECC184)
	move.w	#$00FF,($ECC100)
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
