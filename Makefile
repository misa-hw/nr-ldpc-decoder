SHELL := /bin/bash
PYTHON  ?= /usr/bin/python3
XILINX  ?= $(HOME)/Xilinx/2026.1/Vivado
VIVADO  := source $(XILINX)/settings64.sh &&
VERIBLE ?= $(HOME)/tools/verible/bin
JOBS    ?= 2

# Decoder size and clock
LANES    ?= 48
CORE_MHZ ?= 200

.PHONY: gen project bit prog gui lint clean

gen: rtl/core/sched_pkg.sv

rtl/core/sched_pkg.sv: scripts/gen_schedule.py model/bg1_z384.txt
	$(PYTHON) $< $@

project: | build
	$(VIVADO) cd build && vivado -mode batch -nojournal -log project.log -source ../scripts/create_project.tcl -tclargs $(LANES) $(CORE_MHZ)

bit: project
	$(VIVADO) cd build && vivado -mode batch -nojournal -log build.log -source ../scripts/build.tcl -tclargs $(JOBS)

prog:
	$(VIVADO) cd build && vivado -mode batch -nojournal -log program.log -source ../scripts/program.tcl

gui:
	$(VIVADO) vivado vivado/nr_ldpc.xpr &

lint:
	$(VERIBLE)/verible-verilog-lint --rules_config=.rules.verible_lint rtl/*/*.sv
	verilator --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-DECLFILENAME -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -Wno-UNUSEDPARAM --top-module bench_core -DLANES=$(LANES) -f verif/rtl.f

build:
	mkdir -p build

clean:
	rm -rf build sim vivado .Xil *.jou *.log
