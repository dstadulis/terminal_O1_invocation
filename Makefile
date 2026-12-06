# SPDX-License-Identifier: MIT

.PHONY: all test clean

all: test

test:
	@test -f LICENSE
	@test -f .gitignore
	@test -f .gitattributes
	@test -f lean-toolchain
	@echo "[PASS] Repository governance and build scaffold verified."

clean:
	rm -rf bin/ build/ formal/.lake/
