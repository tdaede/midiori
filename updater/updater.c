#include <conio.h> /* for getch */
#include <doslib.h> /* for SUPER */
#include <stdio.h>

#define FLASH_PAGE_SIZE 0x100
#define FLASH_SECTOR_SIZE 0x1000

#define FLASH_CMD_PAGE_PROGRAM   0x02
#define FLASH_CMD_READ_ARRAY     0x03
#define FLASH_CMD_READ_STATUS    0x05
#define FLASH_CMD_WRITE_ENABLE   0x06
#define FLASH_CMD_SECTOR_ERASE   0x20
#define FLASH_CMD_MFR_DEV_ID     0x9F
#define FLASH_CMD_RESUME_ID      0xAB

#define FLASH_STATUS_BUSY    0x01

#define BITSTREAM_SIZE 135100U

/* We need to round the size up to the next multiple of the flash page size */
#define NPAGES ((BITSTREAM_SIZE + FLASH_PAGE_SIZE - 1U)/FLASH_PAGE_SIZE)
/* For feof() size trick, needs a +1 if BITSTREAM_SIZE%FLASH_PAGE_SIZE == 0 */
#define EVEN_MULT (BITSTREAM_SIZE%FLASH_PAGE_SIZE == 0)
#define BUF_SIZE (NPAGES*FLASH_PAGE_SIZE + EVEN_MULT)

unsigned char flash_resume_id(void);
unsigned flash_info(void);
void flash_erase_sector(unsigned addr);
void flash_write_page(unsigned addr, unsigned short len, char *buf);
int flash_verify(unsigned addr, unsigned short len, char *buf);

static int upload_bitstream(char *buf, unsigned len) {
    unsigned addr, remaining;
    unsigned short page_len;
    int ssp, err;

    ssp = SUPER(0);

    err = 0;

    spi_init();

    /* paranoia */
    flash_wait_ready();

    for(addr = 0; addr < len; addr += FLASH_PAGE_SIZE) {
        remaining = len - addr;
        page_len = (remaining > FLASH_PAGE_SIZE) ?
            (unsigned short)FLASH_PAGE_SIZE :
            (unsigned short)remaining;
        if(addr%FLASH_SECTOR_SIZE == 0) {
            printf("Erasing sector at 0x%x\n", addr);
            flash_erase_sector(addr);
        }
        flash_write_page(addr, page_len, &buf[addr]);
        err = flash_verify(addr, page_len, &buf[addr]);
        if(err) {
            printf("Verification failure for page at 0x%x!\n", addr);
            break;
        }
    }

    SUPER(ssp);
    return err;
}

/* TODO: also unlocks flash, factor out */
static void show_flash_info(void) {
    unsigned ids_packed;
    int ssp, err;
    unsigned short sr;
    unsigned char mfr, dev1, dev2, legacy;

    ssp = SUPER(0);

    err = 0;

    spi_init();

    /* Flash may be in deep sleep so we need to wake it up first */
    /* This command also returns the legacy device ID after 3 dummy bytes */
    legacy = flash_resume_id();
    ids_packed = flash_info();

    SUPER(ssp);

    mfr = ids_packed >> 16;
    dev1 = ids_packed >> 8;
    dev2 = ids_packed;

    printf("Flash ID mfr=0x%02x dev1=0x%02x dev2=0x%02x legacy=0x%02x\n",
           mfr, dev1, dev2, legacy);
}

int main(int argc, char *argv[]) {
    static char buf[BUF_SIZE];
    FILE *f;
    int err, nbytes;

    show_flash_info();

    if(argc != 2) {
        printf("Usage: UPDATER.X BITSTREAM.UPD\n");
        return 1;
    }

    f = fopen(argv[1], "rb");
    if(f == NULL) {
        printf("Could not open input file\n");
        return 1;
    }

    err = 0;
    /* buf guaranteed to be larger than BITSTREAM_SIZE by at least 1 byte */
    nbytes = fread(buf, 1, sizeof(buf), f);
    if(nbytes == BITSTREAM_SIZE && feof(f)) {
        printf("FPGA bitstream will be updated.\n"
               "Press 'y' to continue or any other key to abort.\n");
        if(getch() == 'y') {
            if(upload_bitstream(buf, (unsigned)nbytes) == 0) {
                printf("Gateware update successful, power cycle to apply!\n");
            } else {
                printf("Gateware update failed. "
                       "Set recovery DIP = ON and retry.\n");
            }
        }
    } else {
        if(ferror(f)) {
            printf("Error reading input file\n");
        } else {
            /* Don't bother printing the size we got as it as it won't be
               different for any inputs that are too long. */
            printf("Incorrect input file size: expected %u\n", BITSTREAM_SIZE);
        }
        err = 1;
    }
    fclose(f);
    return err;
}
