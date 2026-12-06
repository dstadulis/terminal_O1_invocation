# SPDX-License-Identifier: MIT

.PHONY: all z3 lean test clean

all: test

z3:
	z3 formal/verify_o1.smt2
	python3 formal/verify_z3.py

lean:
	lake --dir formal build

test: z3
	@cmp -s lean-toolchain formal/lean-toolchain
	@echo "[PASS] Formal Z3 specifications and Lean toolchain parity verified."

clean:
	rm -rf bin/ build/ formal/.lake/
