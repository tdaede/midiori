#!/usr/bin/env python3

import sys

# TODO: NTSC
CLK_CIA_PAL = 709378.92
TCONST_PAL = 1773447
clk = CLK_CIA_PAL
tconst = TCONST_PAL
with open(sys.argv[1], 'w') as f:
    for mul in range(0, 0x100):
        if mul == 0: mul = 1
        time = tconst/(mul*clk)
        code = int(round(256 - time*(4*10**6)/1024))
        code = min(max(code, 0), 0xFF)
        f.write(f'\tdc.b ${code:02X}\n')
