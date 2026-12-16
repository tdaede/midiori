#ifndef FLASH_H
#define FLASH_H

/* Interface for flash access functions */


#define FLASH_PAGE_SIZE 0x100
#define FLASH_SECTOR_SIZE 0x1000

unsigned char flash_resume_id(void);

unsigned flash_info(void);

void flash_erase_sector(unsigned addr);

void flash_write_page(unsigned addr, unsigned short len, char *buf);

int flash_verify(unsigned addr, unsigned short len, char *buf);

#endif
