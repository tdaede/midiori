#include <conio.h> /* for getch */
#include <doslib.h> /* for SUPER */
#include <stdio.h>

#include "flash.h"

#define BASE_ADDR 0x40000

/* Bitstreams are 0x20FBC bytes without any comment field. Round up to next
 * nice-ish hex number */
#define BITSTREAM_SIZE 0x21000
/* We need to round the size up to the next multiple of the flash page size */
#define NPAGES ((BITSTREAM_SIZE + FLASH_PAGE_SIZE - 1U)/FLASH_PAGE_SIZE)
/* For feof() size trick, needs a +1 if BITSTREAM_SIZE%FLASH_PAGE_SIZE == 0 */
#define EVEN_MULT (BITSTREAM_SIZE%FLASH_PAGE_SIZE == 0)
#define BUF_SIZE (NPAGES*FLASH_PAGE_SIZE + EVEN_MULT)

static int validate_bitstream(unsigned char *buf, unsigned len) {
    unsigned short expected;
    /* This is impossibly short for a bistream but guarantees the next accesses
     * are safe. We rely on the magic and CRC to guard against any other issues.
     */
    if(len < 7) {
        printf("Too short\n");
        return -1;
    }

    /* Check magic number and CRC string terminator */
    if(buf[0] != 0xFF || buf[1] != 0x00 || buf[6] != 0x00) {
        printf("Bad magic\n");
        return -1;
    }

    errno = 0;
    /* We already know the number is short enough to truncate the result */
    expected = (unsigned short)strtoul(&buf[2], NULL, 16);
    if(errno != 0) {
        printf("Invalid expected CRC\n");
        return -1;
    }

    if(expected != crc16(0xFFFF, &buf[7], len - 7)) {
        printf("Bad CRC\n");
        return -1;
    }

    return 0;
}

static int upload_bitstream(unsigned char *buf, unsigned len) {
    unsigned i, addr, remaining;
    unsigned short page_len;
    int ssp, err;

    ssp = SUPER(0);

    err = 0;

    spi_init();

    /* Wake flash.
     * Don't bother powering it down in either case since we're either about
     * to reboot and wake it again, or have a failure we might want to debug. */
    flash_resume_id();

    /* paranoia */
    flash_wait_ready();

    for(i = 0; i < len; i += FLASH_PAGE_SIZE) {
        addr = BASE_ADDR + i;
        remaining = len - i;
        page_len = (remaining > FLASH_PAGE_SIZE) ?
            (unsigned short)FLASH_PAGE_SIZE :
            (unsigned short)remaining;
        if(i%FLASH_SECTOR_SIZE == 0) {
            printf("Erasing/programming sector at 0x%x\n", addr);
            flash_erase_sector(addr);
        }
        flash_write_page(addr, page_len, &buf[i]);
        /* Verify each page as it is written to bail if we error early */
        err = flash_verify(addr, page_len, &buf[i]);
        if(err) {
            printf("Verification failure for page at 0x%x!\n", addr);
            break;
        }
    }

    if(err == 0) {
        /* Verify each page one more time since an addressing error could
         * rewrite the same page multiple times */
        for(i = 0; i < len; i += FLASH_PAGE_SIZE) {
            addr = BASE_ADDR + i;
            err = flash_verify(addr, page_len, &buf[i]);
            if(err) {
                printf("Final verification failure for page at 0x%x!\n", addr);
                break;
            }
        }
    }

    SUPER(ssp);
    return err;
}

static void show_flash_info(void) {
    unsigned ids_packed;
    int ssp, err;
    unsigned short sr;
    unsigned char mfr, dev1, dev2, legacy;

    ssp = SUPER(0);

    err = 0;

    spi_init();

    /* Flash may be in deep sleep so we need to wake it up first */
    /* This command also returns the legacy device ID */
    legacy = flash_resume_id();
    ids_packed = flash_info();

    /* Leave flash how we found it */
    flash_deep_power_down();

    SUPER(ssp);

    mfr = ids_packed >> 16;
    dev1 = ids_packed >> 8;
    dev2 = ids_packed;

    printf("Flash ID mfr=0x%02x dev1=0x%02x dev2=0x%02x legacy=0x%02x\n",
           mfr, dev1, dev2, legacy);
}

static int verify_and_upload_bitstream(unsigned char *buf, unsigned len) {
    if(validate_bitstream(buf, len) != 0) {
        printf("Bitstream validation failed\n");
        return -1;
    }

    printf("FPGA bitstream will be updated.\n"
           "Press 'y' to continue or any other key to abort.\n");
    if(getch() == 'y') {
        if(upload_bitstream(buf, len) == 0) {
            printf("Gateware update successful, power cycle to apply!\n");
        } else {
            printf("Gateware update failed. "
                   "Set recovery DIP = ON and retry.\n");
            return -1;
        }
    }
    return 0;
}

static void usage(void) {
    printf("Usage:\n"
           "To update: UPDATER.X BITSTREAM.UPD\n"
           "To get flash info: UPDATER.X -i\n"
           "To print this text: UPDATER.X -h\n"
           "'/' may be used instead of '-' (e.g. '/h')\n");
}


int main(int argc, char *argv[]) {
    static unsigned char buf[BUF_SIZE];
    FILE *f;
    int nbytes;
    int err, eof;

    if(argc != 2) {
        usage();
        return 1;
    }

    if((argv[1][0] == '-' || argv[1][0] == '/') &&strlen(argv[1]) == 2) {
        switch(argv[1][1]) {
            case 'h':
                usage();
                return 0;
            case 'i':
                show_flash_info();
                return 0;
            default:
                usage();
                return 1;
        }
    }


    f = fopen(argv[1], "rb");
    if(f == NULL) {
        printf("Could not open input file\n");
        return 1;
    }

    nbytes = fread(buf, sizeof(buf[0]), sizeof(buf), f);
    err = ferror(f);
    eof = feof(f);
    fclose(f);

    if(err) {
        printf("Error reading input file\n");
        return 1;
    }
    if(!eof) {
        printf("Input file too large\n");
        return 1;
    }

    return verify_and_upload_bitstream(buf, (unsigned)nbytes);
}
