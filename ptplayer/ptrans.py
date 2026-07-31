#!/usr/bin/env python3

import sys

CLK_NTSC = 3579545
CLK_PAL = 3546895
# TODO: NTSC toggle
clk = CLK_PAL

CLK_48K = 48000


with open(sys.argv[1], 'w') as f:
    for div in range(0, 0x1000):
        if div == 0: div = 1
        rate = clk/div
        code = int(round(0x10000*rate/CLK_48K - 1))
        code = min(max(code, 0), 0xFFFF)
        f.write(f'\tdc.w ${code:04X}\n')
