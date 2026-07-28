#!/bin/sh
set -euxo pipefail

yosys -q -p 'synth_ice40 -abc2 -top top -json top.json' \
      top.sv edge_detector.sv counter.sv \
      fifo_ctrl.sv i2s_tx.sv sample_fetch.sv sample_timer.sv sample_fifo.sv \
      sample_mix.sv sync.sv toggle_sync.sv dff.sv ram256x16.sv
nextpnr-ice40 --hx1k --package tq144 --json top.json --pcf top.pcf --asc top.asc --freq 25 &> pnr.txt
icepack top.asc top.bin
