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

#define SPI_SS   0x4000
#define SPI_BUSY 0x8000

#define SPI_CTRL ((volatile unsigned short *)0xECC180)

/* I don't think there's an inline assembler, so... Sorry. */
static unsigned short disable_irqs_arr[] = {
    0x40C0,         /* MOVE.W SR,D0 */
    0x007C, 0x0700, /* ORI.W #$0700,SR */
    0x4E75          /* RTS */
};
static unsigned short move_to_sr_arr[] = {
    0x46EF, 0x0006, /* MOVE.W 6(SP),SR */
    0x4E75          /* RTS */
};

#define DISABLE_IRQS() (((unsigned short (*)(void))disable_irqs_arr)())
#define MOVE_TO_SR(sr) (((void (*)(unsigned short))move_to_sr_arr)((sr)))

static unsigned short cmd_start(void) {
    unsigned short sr;
    sr = DISABLE_IRQS();
    return sr;
}

static void cmd_end(unsigned short sr) {
    *SPI_CTRL = SPI_SS;
    MOVE_TO_SR(sr);
}

static void spi_init(void) {
    while(*SPI_CTRL & SPI_BUSY);
    *SPI_CTRL = SPI_SS;
}

/* returns the byte received while transmitting tx */
static unsigned char spi_tx(unsigned char tx) {
    short rx;
    *SPI_CTRL = (unsigned short)tx;
    while((rx = *SPI_CTRL) & SPI_BUSY);
    return (unsigned char)rx;
}

static void flash_wait_ready(void) {
    unsigned short sr;
    unsigned char stat;
    sr = cmd_start();
    spi_tx(FLASH_CMD_READ_STATUS);
    while(spi_tx(0) & FLASH_STATUS_BUSY);
    cmd_end(sr);
}

static void flash_write_enable(void) {
    unsigned short sr;
    sr = cmd_start();
    spi_tx(FLASH_CMD_WRITE_ENABLE);
    cmd_end(sr);
}

static void flash_addr(unsigned addr) {
    spi_tx((unsigned char)(addr >> 16));
    spi_tx((unsigned char)(addr >> 8));
    spi_tx((unsigned char)addr);
}

static void flash_erase(unsigned addr) {
    unsigned short sr;
    flash_write_enable();
    sr = cmd_start();
    spi_tx(FLASH_CMD_SECTOR_ERASE);
    flash_addr(addr);
    cmd_end(sr);
    flash_wait_ready();
}

static void flash_program(unsigned addr, unsigned char *data, unsigned len) {
    unsigned i;
    unsigned short sr;
    flash_write_enable();
    sr = cmd_start();
    spi_tx(FLASH_CMD_PAGE_PROGRAM);
    flash_addr(addr);
    for(i = 0; i < len; i++) {
        spi_tx(*data++);
    }
    cmd_end(sr);
    flash_wait_ready();
}

static int flash_verify(unsigned addr, unsigned char *data, unsigned len) {
    unsigned i;
    unsigned short sr;
    flash_write_enable();
    sr = cmd_start();
    spi_tx(FLASH_CMD_READ_ARRAY);
    flash_addr(addr);
    for(i = 0; i < len; i++) {
        if(spi_tx(0) != *data++) {
            break;
        }
    }
    cmd_end(sr);
    if(i != len) {
        puts("Page verification failure!");
        return 1;
    }
    return 0;
}

static int upload_bitstream(unsigned char *buf, unsigned len) {
    unsigned addr, remaining;
    int ssp, err;

    ssp = SUPER(0);

    err = 0;

    spi_init();

    /* paranoia */
    flash_wait_ready();

    for(addr = 0; addr < len; addr += FLASH_PAGE_SIZE) {
        remaining = len - addr;
        if(remaining > FLASH_PAGE_SIZE) {
            remaining = FLASH_PAGE_SIZE;
        }
        printf("Flashing page at 0x%x\n", addr);
        if(addr%FLASH_SECTOR_SIZE == 0) {
            flash_erase(addr);
        }
        flash_program(addr, &buf[addr], remaining);
        err = flash_verify(addr, &buf[addr], remaining);
        if(err != 0) {
            break;
        }
    }

    SUPER(ssp);
    return err;
}

static void read_flash_info(void) {
    unsigned addr, remaining;
    int ssp, err;
    unsigned short sr;
    unsigned char mfr, dev1, dev2, legacy;

    ssp = SUPER(0);

    err = 0;

    spi_init();

    /* Flash may be in deep sleep so we need to wake it up first */
    /* This command also returns the legacy device ID after 3 dummy bytes */
    sr = cmd_start();
    spi_tx(FLASH_CMD_RESUME_ID);
    spi_tx(0);
    spi_tx(0);
    spi_tx(0);
    legacy = spi_tx(0);
    cmd_end(sr);
    sr = cmd_start();
    /* the other ID bytes are read normally */
    spi_tx(FLASH_CMD_MFR_DEV_ID);
    mfr = spi_tx(0);
    dev1 = spi_tx(0);
    dev2 = spi_tx(0);
    cmd_end(sr);
    SUPER(ssp);

    printf("Flash ID mfr=0x%02x dev1=0x%02x dev2=0x%02x legacy=0x%02x\n",
           mfr, dev1, dev2, legacy);
}

int main(int argc, char *argv[]) {
    static unsigned char buf[BUF_SIZE];
    FILE *f;
    int err, nbytes;

    read_flash_info();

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
