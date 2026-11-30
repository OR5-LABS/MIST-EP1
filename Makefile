# Makefile -- top-level entry point for MIST-EP1 workflows

.PHONY: all sim test clean help

all: sim

sim:
	./build.sh sim

test:
	./run_tests.sh

clean:
	./build.sh clean
	rm -rf sim/

help:
	@echo "MIST-EP1 Build & Test Targets:"
	@echo "  make              compile RTL & run scalar/vector smoke tests via Verilator"
	@echo "  make sim          run scalar, vector, and RVV 1.0 smoke tests"
	@echo "  make test         run full regression check (expected.txt)"
	@echo "  make clean        clean simulation artifacts"
