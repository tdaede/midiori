* Utility functions for operating the SPI flash hardware on Midiori v3

* SPI control register address
SPI_CTRL = $ECC180

* SPI control/status bits
SPI_SS = $4000
SPI_BUSY = $8000

* Flash Commands
FLASH_CMD_PROGRAM = $02
FLASH_CMD_READ_ARRAY = $03
FLASH_CMD_READ_STATUS = $05
FLASH_CMD_WRITE_ENABLE = $06
FLASH_CMD_ERASE_4K = $20
FLASH_CMD_MFR_DEV_ID = $9F
FLASH_CMD_RESUME_ID = $AB
FLASH_CMD_DEEP_POWER_DOWN = $B9

* SPI macros assume HW pointer in a0

spi_txn	.macro	src,dst
	.local	loop
	move.w	src,(a0)
loop:	move.w	(a0),dst
	bmi.s	loop
	.endm

spi_beg	.macro	sr_save
	move.w	sr,sr_save
	ori.w	#$0700,sr
	.endm

spi_end	.macro	sr_save
	move.w	#SPI_SS,(a0)
	move.w	sr_save,sr
	.endm

* assumes base is in offset(reg) format, dst.hb == 0
* on exit, dst.hb == 0
flash_addr .macro base,dst
	move.b	1+base,dst
	spi_txn	dst,dst
	move.b	2+base,dst
	spi_txn	dst,dst
	move.b	3+base,dst
	spi_txn	dst,dst
	.endm


	.text

* void spi_init(void)
	.global	_spi_init
_spi_init:
	move.l	#SPI_CTRL,a0
initloop:
	move.w	(a0),d0
	bmi.s	initloop
	move.w	#SPI_SS,(a0)
	rts

* unsigned char flash_resume_id(void)
* returns "legacy" ID provided by resume command
	.global	_flash_resume_id
_flash_resume_id:
	move.l	#SPI_CTRL,a0
	* 3 dummy transfers, then get legacy ID
	moveq.l	#3,d1
	spi_beg	d2
	spi_txn	#FLASH_CMD_RESUME_ID,d0
rsloop:	spi_txn	d0,d0
	dbf	d1,rsloop
	spi_end	d2
	rts

* void flash_deep_power_down(void)
* trashes d0/d2
	.global	_flash_deep_power_down
_flash_deep_power_down:
	move.l	#SPI_CTRL,a0
	spi_beg	d2
	spi_txn	#FLASH_CMD_DEEP_POWER_DOWN,d0
	spi_end	d2
	rts

* unsigned long flash_info(void)
* returns {manufacturer, device 1, device 2} as low 3 bytes of d0
	.global	_flash_info
_flash_info:
	move.l	#SPI_CTRL,a0
	spi_beg	d2
	spi_txn	#FLASH_CMD_MFR_DEV_ID,d0
	moveq.l	#0,d1
	* Manufacturer ID
	spi_txn	d1,d0
	swap	d0
	* Device ID 1
	spi_txn	d1,d0
	lsl.w	#8,d0
	* Device ID 2
	spi_txn	d1,d1
	move.b	d1,d0
	spi_end	d2
	rts

* int flash_verify_page(unsigned long addr, unsigned short len,
*                       unsigned char *buf)
* As this function keeps IRQs off for the duration of the verification,
* it is suggested that you limit the invocation size.
	.global	_flash_verify
_flash_verify:
	moveq.l	#0,d0
	move.w	10(sp),d1
	beq.s	vfskip
	subq.w	#1,d1
	move.l	#SPI_CTRL,a0
	spi_beg	d2
	spi_txn	#FLASH_CMD_READ_ARRAY,d0
	flash_addr 4(sp),d0
	move.l	12(sp),a1
vfloop:	* tx data doesn't matter as long as high byte clear
	spi_txn	d0,d0
	cmp.b	(a1)+,d0
	dbne	d1,vfloop
	beq.s	vfok
	* terminated due to ccr==ne, mark failure
	moveq.l	#-1,d0
	bra.s	vfend
	* terminated due to loop count underflow, mark pass
vfok:	moveq.l	#0,d0
vfend:	spi_end	d2
vfskip:	rts

* void flash_write_page(unsigned long addr, unsigned short len,
*                       unsigned char *buf)
* Flash program command max len is 256B
	.global	_flash_write_page
_flash_write_page:
	move.w	10(sp),d1
	beq.s	wrskip
	subq.w	#1,d1
	move.l	#SPI_CTRL,a0
	bsr.s	flash_unlock
	spi_beg	d2
	spi_txn	#FLASH_CMD_PROGRAM,d0
	flash_addr 4(sp),d0
	move.l	12(sp),a1
wrloop:	move.b	(a1)+,d0
	spi_txn	d0,d0
wrtest:	dbf	d1,wrloop
	spi_end	d2
	bra.s	ryloop
wrskip:	rts

* void flash_erase_sector(unsigned long addr)
	.global	_flash_erase_sector
_flash_erase_sector:
	move.l	#SPI_CTRL,a0
	bsr.s	flash_unlock
	spi_beg	d2
	spi_txn	#FLASH_CMD_ERASE_4K,d0
	flash_addr 4(sp),d0
	spi_end	d2
	bra.s	ryloop

* On entry, a0 = SPI pointer
* trashes d0/d2
flash_unlock:
	spi_beg	d2
	spi_txn	#FLASH_CMD_WRITE_ENABLE,d0
	spi_end	d2
	rts

* flash_wait_ready(void)
* We choose to restart the command and re-enable IRQs between iterations
* since this can spin for a while.
* trashes d0/d2/a0
	.global	_flash_wait_ready
_flash_wait_ready:
	move.l	#SPI_CTRL,a0
ryloop:	* ASM functions that already have a0 set up can enter here
	spi_beg	d2
	spi_txn	#FLASH_CMD_READ_STATUS,d0
	* tx data ignored, doesn't matter
	spi_txn	d0,d0
	spi_end	d2
	and.w	#1,d0
	bne.s	ryloop
	rts

* unsigned short crc16(unsigned short init, unsigned char *b, unsigned len)
* return crc16 (initialized with init) of len bytes from b
	.global _crc16
_crc16:
	move.w	6(sp),d0
	move.l	8(sp),a0
	move.l	12(sp),d1
	movem.l	d3-d6,-(sp)
	move.w	#$1021,d5
	bra.s	crc_itest
crc_iloop:
	moveq.l	#7,d6
	move.b	(a0)+,d2
crc_jloop:
	add.w	d0,d0
	scs.b	d3
	add.b	d2,d2
	scs.b	d4
	eor.b	d3,d4
	ext.w	d4
	and.w	d5,d4
	eor.w	d4,d0
	dbf	d6,crc_jloop
crc_itest:
	dbf	d1,crc_iloop
	clr.w	d1
	subq.l	#1,d1
	bcc.s	crc_iloop
crc_done:
	movem.l	(sp)+,d3-d6
	rts
