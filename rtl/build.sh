#!/bin/sh
set -euxo pipefail

yosys -q -p 'synth_ice40 -top top -json top.json' top.sv
nextpnr-ice40 --quiet --hx1k --package tq144 --json top.json --pcf top.pcf --asc top.asc --freq 16
icepack top.asc top.bin
