#!/usr/bin/env python3
from itertools import islice
import sys

if len(sys.argv) != 2:
    sys.exit(f'Usage: {sys.argv[0]} FILE')

with open(sys.argv[1], 'r+b') as f:
    # needs to be mutable
    data = bytearray(f.read())
    if not data.startswith(b'\xFF\x000000\x00'):
        sys.exit('Unexpected input file header')
    f.seek(0)
    crc = 0xFFFF
    for d in islice(data, 7, None):
        for _ in range(8):
            crc <<= 1
            p = 1 if crc&0x10000 else 0
            d <<= 1
            if d&0x100: p ^= 1
            if p: crc ^= 0x1021
            crc &= 0xFFFF
    data[2:6] = f'{crc:04X}'.encode('ascii');
    f.write(data)
