#include <conio.h> /* for getch */
#include <doslib.h> /* for SUPER */
#include <stdio.h>

#include "flash.h"
#include "util.h"

#define BASE_ADDR 0x40000

/* Bitstreams are 0x20FBC bytes without any comment field. Round up to next
 * nice-ish hex number */
#define BITSTREAM_SIZE 0x21000
/* We need to round the size up to the next multiple of the flash page size */
#define NPAGES ((BITSTREAM_SIZE + FLASH_PAGE_SIZE - 1U)/FLASH_PAGE_SIZE)
/* For feof() size trick, needs a +1 if BITSTREAM_SIZE%FLASH_PAGE_SIZE == 0 */
#define EVEN_MULT (BITSTREAM_SIZE%FLASH_PAGE_SIZE == 0)
#define BUF_SIZE (NPAGES*FLASH_PAGE_SIZE + EVEN_MULT)

/* must run in supervisor mode */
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
        printf("Bad magic in header\n");
        return -1;
    }

    errno = 0;
    /* We already know the number is short enough to truncate the result */
    expected = (unsigned short)strtoul(&buf[2], NULL, 16);
    if(errno != 0) {
        printf("Invalid CRC field in header\n");
        return -1;
    }

    if(expected != crc16(0xFFFF, &buf[7], len - 7)) {
        printf("Bad CRC\n");
        return -1;
    }

    return 0;
}

static char *get_bitstream_version(unsigned char *buf) {
    return (char *)&buf[7];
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

/* Mostly exists as a wrapper to manager supervisor state */
static int upload_and_verify_bitstream(unsigned addr, unsigned len,
                                       unsigned char *buf) {
    int ssp, err;

    err = 0;
    ssp = SUPER(0);

    if(upload_bitstream(addr, len, buf) == 0 &&
       verify_bitstream(addr, len, buf) == 0) {
        printf("Gateware update successful, power cycle to apply!\n");
    } else {
        printf("Gateware update failed. "
               "Set 'Gateware' DIP to 'Backup' and retry.\n");
        err = -1;
    }

    SUPER(ssp);
    return err;
}

static void usage(void) {
    printf("Usage:\n"
           "To update: UPDATER.X BITSTREAM.BIN\n"
           "To update without prompt: UPDATER.X -y BITSTREAM.BIN\n"
           "To get flash info: UPDATER.X -i\n"
           "To print this text: UPDATER.X -h\n"
           "'/' may be used instead of '-' (e.g. '/h')\n");
}

int main(int argc, char *argv[]) {
    static unsigned char buf[BUF_SIZE];
    FILE *f;
    int nbytes;
    int err, eof;
    int fileidx;
    short allow;

    if(argc < 2) {
        usage();
        return 1;
    }

    fileidx = 1;
    allow = 0;

    if((argv[1][0] == '-' || argv[1][0] == '/') && strlen(argv[1]) == 2) {
        fileidx++;
        switch(argv[1][1]) {
            case 'h':
                usage();
                return 0;
            case 'i':
                show_flash_info();
                return 0;
            case 'y':
                allow = 1;
                break;
            default:
                usage();
                return 1;
        }
    }

    /* ensure we don't have trailing args */
    if(fileidx != argc - 1) {
        usage();
        return 1;
    }


    f = fopen(argv[fileidx], "rb");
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

    /* safe to cast nbytes to unsigned as we know it is nonnegative */
    if(validate_bitstream(buf, (unsigned)nbytes) != 0) {
        printf("Bitstream validation failed\n");
        return -1;
    }

    printf("FPGA bitstream will be updated to %s.\n",
           get_bitstream_version(buf));
    if(!allow) {
        printf("Press 'y' to continue or any other key to abort.\n");
        if(getch() != 'y') {
            return 0;
        }
    }

    return upload_and_verify_bitstream(BASE_ADDR, (unsigned)nbytes, buf);
}
