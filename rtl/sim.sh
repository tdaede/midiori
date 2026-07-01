#!/bin/sh
set -euxo pipefail

iverilog -g2012 -gassertions -f rtl.f
