#!/bin/sh
set -euxo pipefail
verilator --lint-only top.sv -I /opt/homebrew/Cellar/yosys/0.70/share/yosys/ice40/cells_sim.v --top-module top --bbox-unsup lint.vlt --quiet-stats
iverilog -g2012 -gassertions -f rtl.f
