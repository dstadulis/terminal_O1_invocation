# Contributing to `terminal_O1_invocation`

Thank you for contributing to `terminal_O1_invocation`! Every change in this repository maintains parity across the native macOS Carbon daemon, terminal backend configurations, and machine-checked **Lean 4** + **Z3** formal specifications.

By participating in this project, you agree to abide by our [Code of Conduct](CODE_OF_CONDUCT.md). For security-sensitive issues, follow the private disclosure instructions in [SECURITY.md](SECURITY.md).

---

## Development Prerequisites

- **macOS 11.0+** with Xcode Command Line Tools (`clang` with `Cocoa` and `Carbon` frameworks, `plutil`)
- **Python 3.9+** with `z3-solver` (`python3 -m pip install -r requirements-dev.txt`)
- **Z3 Theorem Prover** (`brew install z3`)
- **Lean 4 (`v4.36.0`)** via [`elan`](https://github.com/leanprover/elan) (`brew install elan-init`), pinned in [`lean-toolchain`](lean-toolchain) and [`formal/lean-toolchain`](formal/lean-toolchain)

---

## Build & Verification Suite

Run the full verification pipeline locally before opening a pull request:

```sh
make build   # Compile Objective-C Carbon daemon (bin/terminal-o1-daemon) with -Wall -Wextra -Werror
make test    # Run daemon --self-test, CLI/config checks, Z3 proofs, and Lean axiom audit
make z3      # Run pure SMT-LIB2 (formal/verify_o1.smt2) and Python Z3 MaxSMT proofs
make lean    # Build Lean 4 formal proofs (lake --dir formal build)
```

All four targets must exit `0` with zero compiler warnings, zero unproven `sorry`/`admit` stubs, and zero custom Lean `axiom` declarations.

---

## Core Engineering & Formal Invariants

1. **Zero Accessibility / `SecureEventInput` Safety:** Global hotkey registration must rely on Carbon `RegisterEventHotKey` rather than `CGEventTap` so invocation continues to work without TCC Accessibility permissions and while macOS `SecureEventInput` is active.
2. **State-Machine & Chord-Table Parity:** Any change to candidate chords (`kChordTable`), `o1_decide_hotkey_action`, or `o1_decide_focus_change` in `src/terminal_o1_daemon.m` must be reflected identically in `scripts/probe_host_and_generate.py`, `formal/verify_o1.smt2`, `formal/verify_z3.py`, and `formal/TerminalO1/`.
3. **Hermetic & Workstation-Neutral Artifacts:**
   - Never commit compiled binaries (`bin/`), rendered user LaunchAgent plists, personal home paths, `.local` hostnames, or workstation-specific application fingerprints.
   - Keep root `lean-toolchain` and `formal/lean-toolchain` identical.
   - Include an `SPDX-License-Identifier: MIT` header at the top of all new source, script, workflow, and build files.
4. **Atomic, Bisect-Safe Commits:** Every commit in a pull request must build and pass `make test` independently in a clean `git archive` checkout, with a clear, non-empty commit message body explaining *why* the change was made.

---

## Submitting Pull Requests

1. Fork the repository and create a topic branch from `main`.
2. Make focused, atomic commits and update [`DESIGN.md`](DESIGN.md), [`README.md`](README.md), and [`CHANGELOG.md`](CHANGELOG.md) when behavior or CLI flags change.
3. Verify `make build && make test && make z3 && make lean` passes cleanly.
4. Open a pull request completing all items in [`.github/PULL_REQUEST_TEMPLATE.md`](.github/PULL_REQUEST_TEMPLATE.md).

## Licensing

By submitting a contribution, you agree that your contribution is licensed under the [MIT License](LICENSE).
