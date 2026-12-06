## Summary

Briefly describe what this pull request changes and why.

## Related Issues

Closes #

## Verification Checklist

- [ ] `make build` succeeds cleanly with zero compiler warnings (`-Wall -Wextra -Werror`)
- [ ] `make test` passes (`./bin/terminal-o1-daemon --self-test` and `python3 scripts/test_suite.py`)
- [ ] `make z3` passes (`z3 formal/verify_o1.smt2` and `python3 formal/verify_z3.py`)
- [ ] `make lean` builds cleanly (`lake --dir formal build` with zero `sorry` and zero custom `axiom`s)
- [ ] New/modified source, script, build, and workflow files include `SPDX-License-Identifier: MIT`
- [ ] Zero hardcoded personal paths, `.local` hostnames, compiled binaries, or workstation-specific fingerprints committed
- [ ] Documentation (`README.md`, `DESIGN.md`, `CHANGELOG.md`) updated if user-facing behavior changed
