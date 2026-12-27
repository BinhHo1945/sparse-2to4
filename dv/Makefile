# Purpose: Entrypoints for SGEMM verification and regression.
# Parameters: TEST, SEED, CFG, SEEDS, PYTHON and optional simulator overrides.
# Operation: Execute from dv/ and store all simulator products in sim_out/.

PYTHON ?= python3
TEST ?= T01
SEED ?= 1
CFG ?= arr8
SEEDS ?= 10

.PHONY: compile run regress golden cov report selfcheck lint ci clean trace

compile lint selfcheck golden cov report clean trace:
	$(PYTHON) regress.py $@ --seeds $(SEEDS)

run:
	$(PYTHON) regress.py run --test $(TEST) --seed $(SEED) --cfg $(CFG)

regress ci:
	$(PYTHON) regress.py $@ --seeds $(SEEDS)
