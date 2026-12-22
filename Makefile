SHELL := /bin/bash
PYTHON  ?= /usr/bin/python3
XILINX  ?= $(HOME)/Xilinx/2026.1/Vivado
VIVADO  := source $(XILINX)/settings64.sh &&
BATCH   := vivado -mode batch -nojournal
VERIBLE ?= $(HOME)/tools/verible/bin

# Decoder size and clock
# Placed and routed for BUILD_MHZ, then set to the clock it really meets
LANES     ?= 48
BUILD_MHZ ?= 312.5
CORE_MHZ  ?= 306.25
OUT       ?= build/p$(LANES)
PLACE    ?= Explore
ROUTE    ?= Explore

# What goes on the board
BIT      ?= bitstream/ldpc_top.bit

# Simulation
TB    ?= dec
TEST  ?= dec_smoke_test
SEED  ?= 1
SEEDS ?= 1

CXXFLAGS := -O3 -march=native -std=c++17 -Wall -Imodel


.PHONY: gen model test-model reference sim fast-sim regress synth impl retune release bit project prog unload demo measure gui lint doc clean

gen: rtl/core/sched_pkg.sv

rtl/core/sched_pkg.sv: scripts/gen_schedule.py model/bg1_z384.txt
	$(PYTHON) $< $@

# Software model
model: build/libnr.so

build/libnr.so: model/libnr.cpp $(wildcard model/*.hpp) | build
	$(CXX) $(CXXFLAGS) -shared -fPIC $< -o $@ -lpthread

build/test_model: model/test_model.cpp $(wildcard model/*.hpp) | build
	$(CXX) $(CXXFLAGS) $< -o $@

test-model: build/test_model
	./build/test_model

build/conventional: model/conventional.cpp $(wildcard model/*.hpp) | build
	$(CXX) $(CXXFLAGS) $< -o $@

# Error rate of a conventional 8-bit decoder, for comparison (a few minutes)
reference: build/conventional
	$(PYTHON) scripts/reference.py results/fer_reference.csv

# Simulation: UVM in xsim, and the whole chip against its software twin in Verilator
sim:
	LANES=$(LANES) $(PYTHON) scripts/sim.py run $(TB) $(TEST) --seed $(SEED)

VBENCH := build/v$(LANES)/Vbench_core

$(VBENCH): $(wildcard rtl/*/*.sv) $(wildcard model/*.hpp) verif/vtb_bench.cpp verif/rtl.f | build
	mkdir -p build/v$(LANES)
	verilator --cc --exe --build -j 3 -O3 -Wno-fatal -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND --top-module bench_core \
	  -GRAMP=3 -GNEAR=8 -DLANES=$(LANES) -CFLAGS "-O1 -march=native -std=c++17 -I$(CURDIR)/model" --Mdir build/v$(LANES) \
	  -f verif/rtl.f verif/vtb_bench.cpp > build/v$(LANES).log
	touch $@

fast-sim: $(VBENCH)
	LANES=$(LANES) $(PYTHON) scripts/fast_sim.py

regress: test-model fast-sim
	LANES=$(LANES) $(PYTHON) scripts/sim.py regress --seeds $(SEEDS) --jobs 2

# FPGA build
synth: | build
	$(VIVADO) cd build && $(BATCH) -log synth.log -source ../scripts/synth.tcl -tclargs $(LANES) $(BUILD_MHZ) ../$(OUT)

impl: | build
	$(VIVADO) cd build && $(BATCH) -log impl.log -source ../scripts/impl.tcl -tclargs ../$(OUT) $(PLACE) $(ROUTE)

# Final clock without moving anything, timing checked again, bitstream and reports
retune: | build
	$(VIVADO) cd build && $(BATCH) -log retune.log -source ../scripts/retune.tcl -tclargs ../$(OUT) $(CORE_MHZ)

# Builds bitstream/ldpc_top.bit again, about an hour: the commit it came from, then the
# repair of its last two paths, which only fits this one placement
RELEASE := b4720c3
release: | build
	test -d build/release || git worktree add --detach build/release $(RELEASE)
	$(MAKE) -C build/release synth impl OUT=build/p48
	$(VIVADO) cd build && $(BATCH) -log repair.log -source ../scripts/repair.tcl -tclargs release/build/p48
	$(MAKE) retune OUT=build/release/build/p48 CORE_MHZ=312.5
	cmp -i 210 build/release/build/p48/ldpc_top.bit bitstream/ldpc_top.bit && echo "same bitstream as in the repository, apart from the time stamp"

bit: synth
	$(MAKE) impl
	$(MAKE) retune

project: | build
	$(VIVADO) cd build && $(BATCH) -log project.log -source ../scripts/create_project.tcl -tclargs $(LANES) $(CORE_MHZ)

gui:
	$(VIVADO) vivado vivado/nr_ldpc.xpr &

prog: | build
	$(VIVADO) cd build && $(BATCH) -log program.log -source ../scripts/program.tcl -tclargs $(abspath $(BIT))

unload: | build
	$(VIVADO) cd build && $(BATCH) -log unload.log -source ../scripts/unload.tcl

# Load the board and show it working
demo: build/libnr.so prog
	$(PYTHON) sw/host/ldpc.py demo

# All board measurements in one go, about 15 minutes. The log is part of the results.
measure: build/libnr.so prog
	set -o pipefail; ( $(PYTHON) sw/host/ldpc.py info && \
	  $(PYTHON) sw/host/ldpc.py speed && \
	  $(PYTHON) sw/host/ldpc.py speed --early --iters 10 && \
	  $(PYTHON) sw/host/ldpc.py verify --frames 20000000 --chunk 100000 && \
	  $(PYTHON) sw/host/ldpc.py soak --seconds 300 --step 30 && \
	  $(PYTHON) sw/host/ldpc.py demo ) | tee results/board.txt

lint:
	$(VERIBLE)/verible-verilog-lint --rules_config=.rules.verible_lint rtl/*/*.sv
	verilator --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-DECLFILENAME -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -Wno-UNUSEDPARAM --top-module bench_core -DLANES=$(LANES) -f verif/rtl.f

doc: doc/arch.svg doc/decoder.svg doc/verif.svg results/fer.svg

results/fer.svg: scripts/plot_fer.py results/fer_board.csv results/fer_reference.csv
	$(PYTHON) $<

doc/%.svg: doc/%.dot
	dot -Tsvg $< -o $@
	dot -Tpng -Gdpi=110 $< -o $(@:.svg=.png)

build:
	mkdir -p build

clean:
	rm -rf build sim vivado .Xil *.jou *.log
