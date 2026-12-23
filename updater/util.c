#include "flash.h"

/* must run in supervisor mode */
int upload_bitstream(unsigned addr, unsigned len, unsigned char *buf) {
    unsigned i, remaining;
    unsigned short page_len;

    if(addr%FLASH_SECTOR_SIZE != 0) {
        printf("Flash programming address must be multiple of sector size\n");
        return -1;
    }

    spi_init();

    /* Wake flash.
     * Don't bother powering it down in either case since we're either about
     * to reboot and wake it again or have a failure we might want to debug. */
    flash_resume_id();

    /* paranoia */
    flash_wait_ready();

    for(i = 0; i < len; i += FLASH_PAGE_SIZE, addr += FLASH_PAGE_SIZE) {
        remaining = len - i;
        page_len = (remaining > FLASH_PAGE_SIZE) ?
            (unsigned short)FLASH_PAGE_SIZE :
            (unsigned short)remaining;
        if(i%FLASH_SECTOR_SIZE == 0) {
            /* Address is 24-bit so we want 6 digits */
            printf("Erasing/programming sector at 0x%06x\n", addr);
            flash_erase_sector(addr);
        }
        flash_write_page(addr, page_len, &buf[i]);
        /* Verify each page as it is written so we can bail if we error early */
        if(flash_verify(addr, page_len, &buf[i]) != 0) {
            printf("Programming failure for page at 0x%x!\n", addr);
            return -1;
        }
    }

    return 0;
}

/* must run in supervisor mode */
int verify_bitstream(unsigned addr, unsigned len, unsigned char *buf) {
    unsigned i, remaining;
    unsigned short page_len;

    /* No alignment requirement for verification */
    for(i = 0; i < len; i += FLASH_PAGE_SIZE, addr += FLASH_PAGE_SIZE) {
        remaining = len - i;
        page_len = (remaining > FLASH_PAGE_SIZE) ?
            (unsigned short)FLASH_PAGE_SIZE :
            (unsigned short)remaining;
        if(flash_verify(addr, page_len, &buf[i]) != 0) {
            printf("Verification failure for page at 0x%x!\n", addr);
            return -1;
        }
    }

    return 0;
}
