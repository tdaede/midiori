OUTNAME = top
BUILDDIR = build
OUTPATH = $(BUILDDIR)/$(OUTNAME)
CHECKSUM = ./checksum.py

DESIGN_DEPS = $(BUILDDIR)/deps

YOSYS_DAT := $(shell yosys-config --datdir)
CELLS_SIM = $(YOSYS_DAT)/ice40/cells_sim.v

DOTF = midiori.f
TB = tb.f
PCF = midiori.pcf
JSON = $(OUTPATH).json
ASC = $(OUTPATH).asc
BIN = $(OUTPATH).bin
PNR = $(OUTPATH)_pnr.txt
SIM = $(OUTPATH).sim
RECOVERY = $(BUILDDIR)/recovery.bin
MULTI = $(BUILDDIR)/multi.bin
FLASH = $(BUILDDIR)/flash.bin

# make version without dep so it's always up to date with RTL
VERSION := $(shell date +"%Y%m%d")

.PHONY: bitstream
bitstream: $(BIN)

.PHONY: clean
clean:
	rm -rf build

.PHONY: lint
lint:
	verilator --lint-only top.sv -DNO_VERSION -I $(CELLS_SIM) --top-module top --bbox-unsup lint.vlt --quiet-stats

.PHONY: sim
sim: $(SIM)

$(JSON): $(DOTF) | $(BUILDDIR)
# need to make deps separately because synth path inserts tempfiles
# TODO: Midi version reg should not be different from bitstream comment field
	yosys -q -E $(DESIGN_DEPS)_tmp -DNO_VERSION -p 'read_verilog_file_list -f $(DOTF);'
	printf $(JSON) > $(DESIGN_DEPS)
	cat $(DESIGN_DEPS)_tmp >> $(DESIGN_DEPS)
	rm $(DESIGN_DEPS)_tmp
	./make_version.py > version_string.svh
	yosys -q -p 'read_verilog_file_list -f $(DOTF); synth_ice40 -top $(OUTNAME) -json $(JSON)'

$(ASC) $(PNR): $(JSON) | $(BUILDDIR)
	nextpnr-ice40 --hx4k --package tq144 --json $(JSON) --pcf $(PCF) --asc $(ASC) &> $(PNR)
	awk 'NR==2{print "0000"; print "$(VERSION)";}1' $(ASC) > $(ASC)_TMP
	mv $(ASC)_TMP $(ASC)

$(BIN): $(ASC) | $(BUILDDIR)
	icepack -m1 $(ASC) $@
	$(CHECKSUM) $@

# TODO: could figure out deps for real but this builds more or less instantly
.PHONY: $(SIM)
$(SIM): $(TB) | $(BUILDDIR)
	CELLS_SIM=$(CELLS_SIM) iverilog -g2012 -gassertions -DNO_VERSION -f $(TB) -o $@
	$(SIM) -fst

$(BUILDDIR):
	mkdir -p $@

# multi target is for development! Normal users should not care about it!
.PHONY: multi
multi: $(MULTI)

# icemulti needs differently named images so we make a copy
$(RECOVERY): $(BIN) | $(BUILDDIR)
	cp $(BIN) $@

$(MULTI): $(BIN) $(RECOVERY) | $(BUILDDIR)
	icemulti -c -a18 $(RECOVERY) $(BIN) -o $@

# flash target just multi padded to full flash size
.PHONY: flash
flash: $(FLASH)

$(FLASH): $(MULTI)
	dd if=/dev/zero bs=1m count=1 | LC_ALL=C tr '\0' '\377' > $@
	dd if=$(MULTI) of=$@ conv=notrunc

-include $(DESIGN_DEPS)
