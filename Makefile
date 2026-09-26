.PHONY: verify correctness-unit correctness-whole matrix c1 p234 deadline experiments figures fpga

PYTHON ?= python3

verify:
	$(PYTHON) scripts/reproduction/verify_release.py

correctness-unit:
	bash scripts/correctness/run_unit.sh

correctness-whole:
	bash scripts/correctness/run_whole_core.sh

matrix:
	$(PYTHON) scripts/reproduction/run_experiments.py matrix

c1:
	$(PYTHON) scripts/reproduction/run_experiments.py c1

p234:
	$(PYTHON) scripts/reproduction/run_experiments.py p234

deadline:
	$(PYTHON) scripts/reproduction/run_experiments.py deadline1 deadline2

experiments:
	$(PYTHON) scripts/reproduction/run_experiments.py all

figures:
	$(PYTHON) scripts/reproduction/reproduce_figures.py

fpga:
	$(PYTHON) experiments/formal/scripts/run_ppa_pkg.py

