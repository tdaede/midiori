#!/bin/sh
set -euxo pipefail

yosys -q -p 'read_verilog_file_list -f midiori.f;
      synth_ice40 -top top -json top.json'
nextpnr-ice40 --hx4k --package tq144 --json top.json --pcf top.pcf --asc top.asc &> pnr.txt
icepack top.asc top.bin
