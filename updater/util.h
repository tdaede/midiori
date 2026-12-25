#ifndef UTIL_H
#define UTIL_H

int upload_bitstream(unsigned addr, unsigned len, unsigned char *buf);

int verify_bitstream(unsigned addr, unsigned len, unsigned char *buf);

#endif
