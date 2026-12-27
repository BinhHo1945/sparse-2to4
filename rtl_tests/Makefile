# -----------------------------------------------------------------------------
# Purpose:
#   Build and run the small RTL regression tb_rtl_basic.sv.
#
# Ports/Parameters (make variables):
#   ARR       : array size, 8 (default) or 16.
#   VERILATOR : Verilator executable.
#   VLIB/VLOG/VSIM : Questa executables (put Questa win64 on PATH).
#
# Operation:
#   make -C rtl_tests test            both simulators, ARR=8
#   make -C rtl_tests test ARR=16     both simulators, ARR=16
#   make -C rtl_tests verilator       Verilator only (two-state)
#   make -C rtl_tests questa          Questa only (four-state, FUNC-009)
#   A run passes only if the testbench prints ALL TESTS PASSED. Recipes run
#   from the repository root; all output goes under sim_out/.
# -----------------------------------------------------------------------------
ROOT := ..
ARR  ?= 8

VERILATOR ?= verilator
VLIB      ?= vlib
VLOG      ?= vlog
VSIM      ?= vsim

TB       := rtl_tests/tb_rtl_basic.sv
FILELIST := rtl/rtl.f
OUT      := sim_out/rtl_tests/arr$(ARR)
VL_DIR   := $(OUT)/verilator
QS_DIR   := $(OUT)/questa

.PHONY: test verilator questa

test: verilator questa

# -O1 keeps the generated model linkable with MSYS2 GCC. Testbench style
# warnings are not fatal; the RTL itself is linted by rtl/Makefile.
verilator:
	mkdir -p $(ROOT)/$(VL_DIR)
	cd $(ROOT) && $(VERILATOR) --binary --timing -Wno-fatal -j 0 \
	  -MAKEFLAGS OPT_FAST=-O1 -MAKEFLAGS OPT_SLOW=-O1 -MAKEFLAGS OPT_GLOBAL=-O1 \
	  --top-module tb_rtl_basic -GARR=$(ARR) --Mdir $(VL_DIR) -o tb \
	  -f $(FILELIST) $(TB)
	cd $(ROOT) && ./$(VL_DIR)/tb | tee $(VL_DIR)/run.log
	grep -q "ALL TESTS PASSED" $(ROOT)/$(VL_DIR)/run.log

questa:
	cd $(ROOT) && rm -rf $(QS_DIR) && mkdir -p $(QS_DIR) && $(VLIB) $(QS_DIR)/work
	cd $(ROOT) && $(VLOG) -sv -quiet -work $(QS_DIR)/work -f $(FILELIST) $(TB)
	cd $(ROOT) && $(VSIM) -c -quiet -work $(QS_DIR)/work -l $(QS_DIR)/run.log \
	  -wlf $(QS_DIR)/vsim.wlf -voptargs=+acc -gARR=$(ARR) tb_rtl_basic -do "run -all; quit -f"
	grep -q "ALL TESTS PASSED" $(ROOT)/$(QS_DIR)/run.log
