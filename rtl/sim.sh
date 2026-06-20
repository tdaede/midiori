#!/bin/sh
set -euxo pipefail

iverilog -g2012 -f rtl.f
