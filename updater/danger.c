/* This program is for development, not normal use! If you want to update the
 * firmware of your Midiori, look at updater.c! Misusing this program could
 * require a flash programmer to restore your Midiori! */


#include <doslib.h> /* for SUPER */
#include <stdio.h>

#include "flash.h"
#include "util.h"

/* Should be multiple of flash sector size */
#define BUF_SIZE 0x40000

int main(int argc, char *argv[]) {
    static unsigned char buf[BUF_SIZE];
    FILE *f;
    unsigned i, addr;
    int nbytes, err, ssp;

    if(argc != 2) {
        return 1;
    }

    f = fopen(argv[1], "rb");
    if(f == NULL) {
        printf("Could not open input file\n");
        return 1;
    }

    err = 0;
    addr = 0;
    ssp = SUPER(0);
    do {
        nbytes = fread(buf, sizeof(buf[0]), sizeof(buf), f);
        if(ferror(f)) {
            printf("Error reading input file\n");
            err = 1;
            break;
        }

        if(upload_bitstream(addr, (unsigned)nbytes, buf) != 0) {
            err = 1;
            break;
        }
        if(verify_bitstream(addr, (unsigned)nbytes, buf) != 0) {
            err = 1;
            break;
        }
        /* buffer size is a multiple of the flash page size */
        addr += sizeof(buf);
    } while(!feof(f));
    SUPER(ssp);
    fclose(f);
    return err;
}
