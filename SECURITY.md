# Security Policy

## Supported Versions

Security fixes are maintained for the latest release series on `main`:

| Version | Supported |
| :--- | :---: |
| `0.2.x` | Yes |
| `< 0.2.0` | No |

## Reporting a Vulnerability

**Please do not report security vulnerabilities through public GitHub issues, discussions, or pull requests.**

Instead, report suspected vulnerabilities privately via **GitHub Security Advisories**:

- **Private Advisory Submission:** <https://github.com/dstadulis/terminal_O1_invocation/security/advisories/new>

Please include:
1. Affected component (`src/terminal_o1_daemon.m`, `backends/wezterm/`, `backends/iterm2/`, `scripts/probe_host_and_generate.py`, or CI workflows).
2. macOS version, architecture (`arm64` or `x86_64`), and terminal emulator version.
3. Minimal reproduction steps and security impact assessment.

You can expect an initial acknowledgment within **72 hours** and coordinated disclosure once a fix and regression test are verified.

## Security Architecture Notes

`terminal_O1_invocation` is intentionally designed with a minimal local attack surface:

- **No Keystroke Interception (`CGEventTap`) or Accessibility TCC Grants:** `terminal-o1-daemon` registers only a single Carbon `RegisterEventHotKey` binding via `WindowServer` (`GetApplicationEventTarget()`). It cannot read arbitrary keystrokes and remains compatible with macOS `SecureEventInput`.
- **No Network Listeners or Elevated Privileges:** The daemon runs strictly as an unprivileged user-session `NSApplicationActivationPolicyAccessory` agent.
- **Safe LaunchAgent Log & Plist Handling:** LaunchAgent templates write logs only under user-owned `~/Library/Logs/terminal-o1` (`0700`) rather than world-writable `/tmp`, and plist generation uses Python's `plistlib` serializer rather than raw string substitution.
- **User Command Backend (`--backend command`):** Passing `--backend command --exec <cmd>` executes the user-supplied command via `/bin/sh -c` with the invoking user's privileges; never pass untrusted input to `--exec` or `~/.config/wezterm/quick-overrides.lua`.
