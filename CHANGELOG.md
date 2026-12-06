# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.2.0] - 2026-12-06

### Added

- **Native macOS Carbon $O(1)$ Hotkey Daemon (`src/terminal_o1_daemon.m`):**
  - Zero-permission, `SecureEventInput`-safe global hotkey agent (`NSApplicationActivationPolicyAccessory`) built on Carbon `RegisterEventHotKey` + `NSWorkspaceDidActivateApplicationNotification`.
  - Isolated WezTerm visor supervision (`--backend wezterm`), generic `.app` bundle toggling (`--backend app --bundle-id <id>`), and custom command execution (`--backend command --exec <cmd>`).
  - Pure verified C state-machine decision functions (`o1_decide_hotkey_action`, `o1_decide_focus_change`) and `--self-test` suite covering all 15 candidate global chords.
- **Terminal Backend Configurations & Install Targets (`backends/`, `Makefile`):**
  - Isolated WezTerm visor Lua configuration (`backends/wezterm/wezterm-quick.lua`) positioning a borderless `org.wezfurlong.wezterm.quick` top-of-screen visor (`45%` height, `0ms` animation, floating window level) with optional `~/.config/wezterm/quick-overrides.lua` user hook.
  - Hardened LaunchAgent plist template (`backends/wezterm/launchagent.plist.template`) logging under user-owned `~/Library/Logs/terminal-o1` and `Makefile` `install-wezterm` / `uninstall-wezterm` / `install-iterm2` / `uninstall-iterm2` targets.
  - iTerm2 Dedicated Hotkey Window Dynamic Profile (`backends/iterm2/iterm2-quick-terminal.json`) for zero-animation, cursor-display, `All Spaces` $O(1)$ invocation on `Ctrl + ;`.
- **Host Shortcut Collision Scanner (`scripts/probe_host_and_generate.py`):**
  - Read-only macOS shortcut collision probe auditing 15 candidate chords across `com.apple.symbolichotkeys`, POSIX TTY C0 control codes, Cocoa key bindings, and installed developer applications, plus `plistlib`-backed config generation flags.
- **Lean 4 (`v4.36.0`) & Z3 Formal Verification (`formal/`):**
  - Terminal-agnostic Lean 4 specification and proofs (`formal/TerminalO1/`) establishing `SatisfiesDesktopAndSecureO1`, `SatisfiesUniversalFullScreenO1`, toggle-off focus restoration, comparative backend theorems (`iTerm2`, `WezTerm` stock/bridge/patched, `Ghostty`, generic `.app`), and reference host chord optimality.
  - Independent Z3 SMT-LIB2 (`formal/verify_o1.smt2`) and hermetic symbolic Python Z3 (`formal/verify_z3.py`) proofs across all $2^{17}$ symbolic `HostEnv` states.
- **Automated Testing, Supply-Chain-Hardened CI, & Governance:**
  - End-to-end automated regression suite (`scripts/test_suite.py`).
  - SHA-pinned GitHub Actions macOS CI workflow (`.github/workflows/ci.yml`), Dependabot configuration (`.github/dependabot.yml`), MIT `LICENSE`, and community health documentation (`CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, `SECURITY.md`, issue/PR templates).

[Unreleased]: https://github.com/dstadulis/terminal_O1_invocation/compare/v0.2.0...HEAD
[0.2.0]: https://github.com/dstadulis/terminal_O1_invocation/releases/tag/v0.2.0
