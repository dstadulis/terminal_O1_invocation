# SPDX-License-Identifier: MIT

ifeq ($(origin CC),default)
CC := clang
endif
CC      ?= clang
CFLAGS  := -O2 -Wall -Wextra -Wpedantic -Werror -fobjc-arc -mmacosx-version-min=11.0
LDFLAGS := -framework Cocoa -framework Carbon

DAEMON_SRC := src/terminal_o1_daemon.m
DAEMON_BIN := bin/terminal-o1-daemon

.PHONY: all build z3 lean test clean

all: build

build: $(DAEMON_BIN)

$(DAEMON_BIN): $(DAEMON_SRC)
	@mkdir -p bin
	$(CC) $(CFLAGS) $(DAEMON_SRC) $(LDFLAGS) -o $(DAEMON_BIN)

z3:
	z3 formal/verify_o1.smt2
	python3 formal/verify_z3.py

lean:
	lake --dir formal build

test: build z3
	./$(DAEMON_BIN) --self-test
	plutil -lint backends/wezterm/launchagent.plist.template

clean:
	rm -rf bin/ build/ formal/.lake/
