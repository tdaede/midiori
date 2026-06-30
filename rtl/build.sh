#!/bin/sh
set -euxo pipefail

yosys -q -p 'synth_ice40 -top top -json top.json' top.sv edge_detector.sv \
      fifo.sv i2s_tx.sv sample_fetch.sv sample_timer.sv sync.sv \
      toggle_sync.sv dff.sv
nextpnr-ice40 --quiet --hx1k --package tq144 --json top.json --pcf top.pcf --asc top.asc --freq 25
icepack top.asc top.bin
