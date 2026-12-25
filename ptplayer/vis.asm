; pattern visualizer for ProTracker modules

; init
vis_init:
	rts
	; get screen mode
	moveq.l	#-1,d1
	moveq.l	#$10,d0
	trap	#$F
	move.w	d0,old_mode
	; switch to lowres mode
	moveq.l	#11,d1 ; 256x256,15K
	moveq.l	#$10,d0
	trap	#$F
	; init Cynthia
	move.w	#$C0,d0
	trap	#$F
	lea	($F3A000),a0 ;font base
	move.w	#$FFFF,(vis_started)
	rts

; run one update tick
; in:
; a0 = MOD pointer
; d0 = order
; d1 = pattern
; d2 = row
vis_update:
	cmp.w	(old_order),d0
	bne.s	.1
	cmp.w	(old_pattern),d1
	bne.s	.1
	cmp.w	(old_row),d2
	beq.s	.2
.1:	movem.l	d0-d7/a0-a6,-(sp)
	move.w	d0,(old_order)
	move.w	d1,(old_pattern)
	move.w	d2,(old_row)
	lea	1084(a0),a2 ; everyone gives the pattern offset in decimal
	; 2^6 rows, 2^4 bytes per row
	lsl.l	#6,d1
	add.l	d2,d1
	lsl.l	#4,d1
	add.l	d1,a2
	lea	vis_buf(pc),a3
	bsr.s	vis_format_chan
	bsr.s	vis_format_chan
	bsr.s	vis_format_chan
	bsr.s	vis_format_chan
	move.l	#$0D0A0000,(a3)
	lea	vis_buf(pc),a1
	moveq.l	#$21,d0
	trap	#$F
	movem.l	(sp)+,d0-d7/a0-a6
.2:	rts

vis_format_chan:
	; get note string
	move.w	(a2)+,d0
	and.w	#$0FFF,d0
	bne.s	.1
	move.l	empty(pc),(a3)+
	bra.s	.2
.1:	bsr.s	vis_get_note
	move.l	(a0),(a3)+
	; get instrument string
.2:	moveq.l	#0,d0
	move.b	(a2),d0
	lsr.b	#4,d0
	move.b	-2(a2),d1
	and.b	#$F0,d1
	or.b	d1,d0
	add.b	d0,d0
	lea	inststr(pc),a0
	move.w	(a0,d0.w),(a3)+
	; note: this will misalign a3
	move.b	#$20,(a3)+
	move.w	(a2)+,d0
	and.w	#$0FFF,d0
	bne.s	.3
	moveq.l	#$2D,d0
	move.b	d0,(a3)+
	move.b	d0,(a3)+
	move.b	d0,(a3)+
	bra.s	.5
.3:	lea	chartab(pc),a0
	addq.l	#3,a3
	moveq.l	#2,d7
.4:	move.w	d0,d1
	and.w	#$0F,d1
	move.b	(a0,d1.w),-(a3)
	lsr.w	#4,d0
	dbra	d7,.4
	addq.l	#3,a3
.5:	move.w	#$2020,(a3)+
	rts

vis_get_note:
	; adapted from ptplayer
	lea	mt_PeriodTable(pc),a0
	moveq	#36-1,d7
	moveq	#-4,d1
.1:	addq.w	#4,d1
	cmp.w	(a0)+,d0
	dbhs	d7,.1
	; d1 now offset in note table
	lea	notestr(pc),a0
	lea	(a0,d1.w),a0
	rts

vis_buf:
	ds.b	128
empty:
	dc.b	"--- "
inststr:
	dc.b	"--", "01", "02", "03", "04", "05", "06", "07"
	dc.b	"08", "09", "10", "11", "12", "13", "14", "15"
	dc.b	"16", "17", "18", "19", "20", "21", "22", "23"
	dc.b	"24", "25", "26", "27", "28", "29", "30", "31"

	even
vis_done:
	move.w	old_mode,d1
	moveq.l	#$10,d0
	trap	#$F
	rts

vis_started:
	dc.w	0
old_mode:
	dc.w	-1
old_order:
	dc.w	-1
old_pattern:
	dc.w	-1
old_row:
	dc.w	-1

	even
notestr:
	include	notestr.asm
