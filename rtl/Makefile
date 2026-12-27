# -----------------------------------------------------------------------------
# Purpose:
#   RTL static checks: Verilator lint and Questa compile, for ARR = 8 and 16.
#
# Ports/Parameters (make variables):
#   VERILATOR : Verilator executable.
#   VLIB/VLOG/VOPT : Questa executables (put Questa win64 on PATH).
#
# Operation:
#   make -C rtl [lint|questa|all]
#   Recipes run from the repository root so that the paths in rtl/rtl.f
#   resolve. Build output goes under sim_out/.
# -----------------------------------------------------------------------------
ROOT := ..

VERILATOR ?= verilator
VLIB      ?= vlib
VLOG      ?= vlog
VOPT      ?= vopt

FILELIST := rtl/rtl.f
TOP      := sparse_gemm_top
QDIR     := sim_out/rtl_questa
ARRS     := 8 16

.PHONY: all lint questa

all: lint questa

lint:
	for a in $(ARRS); do \
	  (cd $(ROOT) && $(VERILATOR) --lint-only -Wall -f $(FILELIST) \
	     --top-module $(TOP) -GARR=$$a) || exit 1; \
	  echo "LINT CLEAN ARR=$$a"; \
	done

# vopt elaborates each array size, which vlog alone does not.
questa:
	cd $(ROOT) && rm -rf $(QDIR) && mkdir -p $(QDIR) && $(VLIB) $(QDIR)/work
	cd $(ROOT) && $(VLOG) -sv -work $(QDIR)/work -f $(FILELIST)
	for a in $(ARRS); do \
	  (cd $(ROOT) && $(VOPT) -work $(QDIR)/work $(TOP) -GARR=$$a -o opt$$a) || exit 1; \
	done
