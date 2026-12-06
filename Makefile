# SPDX-License-Identifier: MIT

ifeq ($(origin CC),default)
CC := clang
endif
CC      ?= clang
CFLAGS  := -O2 -Wall -Wextra -Wpedantic -Werror -fobjc-arc -mmacosx-version-min=11.0
LDFLAGS := -framework Cocoa -framework Carbon

PREFIX  ?= $(HOME)/.local
CHORD   ?= ctrl_semicolon

DAEMON_SRC := src/terminal_o1_daemon.m
DAEMON_BIN := bin/terminal-o1-daemon

INSTALL_BIN_DIR     := $(PREFIX)/bin
INSTALL_BIN         := $(INSTALL_BIN_DIR)/terminal-o1-daemon
WEZTERM_CFG_DIR     := $(HOME)/.config/terminal-o1
WEZTERM_CFG         := $(WEZTERM_CFG_DIR)/wezterm-quick.lua
LOG_DIR             := $(HOME)/Library/Logs/terminal-o1
LAUNCHAGENTS_DIR    := $(HOME)/Library/LaunchAgents
WEZTERM_PLIST       := $(LAUNCHAGENTS_DIR)/com.user.terminal-o1.wezterm.plist
ITERM2_PROFILES_DIR := $(HOME)/Library/Application Support/iTerm2/DynamicProfiles
ITERM2_PROFILE_JSON := $(ITERM2_PROFILES_DIR)/iterm2-quick-terminal.json

.PHONY: all build probe z3 lean test clean \
        install-wezterm uninstall-wezterm install-iterm2 uninstall-iterm2

all: build

build: $(DAEMON_BIN)

$(DAEMON_BIN): $(DAEMON_SRC)
	@mkdir -p bin
	$(CC) $(CFLAGS) $(DAEMON_SRC) $(LDFLAGS) -o $(DAEMON_BIN)

probe:
	python3 scripts/probe_host_and_generate.py

z3:
	z3 formal/verify_o1.smt2
	python3 formal/verify_z3.py

lean:
	lake --dir formal build

test: build probe z3
	./$(DAEMON_BIN) --self-test
	plutil -lint backends/wezterm/launchagent.plist.template

install-wezterm: build
	mkdir -p "$(INSTALL_BIN_DIR)"
	install -m 0755 "$(DAEMON_BIN)" "$(INSTALL_BIN)"
	mkdir -p "$(WEZTERM_CFG_DIR)"
	install -m 0644 backends/wezterm/wezterm-quick.lua "$(WEZTERM_CFG)"
	mkdir -p "$(HOME)/Library/Logs"
	[ -d "$(LOG_DIR)" ] || mkdir -m 0700 "$(LOG_DIR)"
	mkdir -p "$(LAUNCHAGENTS_DIR)"
	python3 scripts/probe_host_and_generate.py \
		--chord "$(CHORD)" \
		--daemon-bin "$(INSTALL_BIN)" \
		--wezterm-config "$(WEZTERM_CFG)" \
		--log-dir "$(LOG_DIR)" \
		--write-wezterm-plist "$(WEZTERM_PLIST)"
	launchctl bootout "gui/$$(id -u)/com.user.terminal-o1.wezterm" 2>/dev/null || true
	launchctl bootstrap "gui/$$(id -u)" "$(WEZTERM_PLIST)"

uninstall-wezterm:
	launchctl bootout "gui/$$(id -u)/com.user.terminal-o1.wezterm" 2>/dev/null || true
	rm -f "$(WEZTERM_PLIST)" "$(INSTALL_BIN)" "$(WEZTERM_CFG)"
	rmdir "$(WEZTERM_CFG_DIR)" 2>/dev/null || true

install-iterm2:
	mkdir -p "$(ITERM2_PROFILES_DIR)"
	python3 scripts/probe_host_and_generate.py \
		--chord "$(CHORD)" \
		--write-iterm-json "$(ITERM2_PROFILE_JSON)"

uninstall-iterm2:
	rm -f "$(ITERM2_PROFILE_JSON)"

clean:
	rm -rf bin/ build/ formal/.lake/
